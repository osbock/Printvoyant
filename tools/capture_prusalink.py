#!/usr/bin/env python3
"""Read-only capture of what a Prusa printer exposes over PrusaLink, for
Printvoyant driver development (MK4, MK3.9, Core One, XL, MINI).

It only READS: HTTP GETs on PrusaLink's API, a short status poll and TCP
port checks. It never uploads, starts, pauses or deletes anything.

Output is scrubbed: IP addresses, serial numbers, host names and print
file names are replaced. Check it before sharing.

Auth: PrusaLink uses an API key (X-Api-Key) or HTTP Digest (user + password)
depending on firmware. Give the key with --api-key-file or the
PRUSALINK_API_KEY environment variable, or --user NAME (asks for the
password). Nothing secret is printed or written out.

Python 3.8+, standard library only.

Usage:
  python3 tools/capture_prusalink.py --host prusa.local --label idle --api-key-file key.txt
"""
import argparse
import datetime as dt
import getpass
import json
import os
import re
import socket
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

VERSION = "1"
ENDPOINTS = {
    "api_version": "/api/version",
    "v1_info": "/api/v1/info",
    "v1_status": "/api/v1/status",
    "v1_job": "/api/v1/job",
    "v1_storage": "/api/v1/storage",
    "v1_cameras": "/api/v1/cameras",
    "v1_transfer": "/api/v1/transfer",
    "legacy_printer": "/api/printer",
    "legacy_job": "/api/job",
    "legacy_connection": "/api/connection",
}
PORTS = [80, 443, 554, 8080, 8554]

_OCT = r"(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)"
IP_RE = re.compile(r"(?<![\d.])%s(?:\.%s){3}(?![\d.])" % (_OCT, _OCT))
MAC_RE = re.compile(r"\b(?:[0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}\b")
SENSITIVE_KEY = re.compile(r"(serial|^sn$|token|secret|passw|api_?key|^key$|"
                           r"hostname|email|^mac$|uuid|^owner)", re.I)


class Scrubber:
    def __init__(self, host):
        self.repl = {}
        if host and not IP_RE.fullmatch(host):
            self.repl[host] = "printer.local"
            self.repl[host.split(".")[0]] = "printer"

    def add(self, s):
        """Remember a print file name (full path, base name and stem)."""
        if not isinstance(s, str):
            return
        stem = re.sub(r"\.(b?gcode|bgc)$", "", os.path.basename(s), flags=re.I)
        for v in (s, os.path.basename(s), stem):
            if len(v) >= 3 and v.strip("/") not in ("usb", "local", "sdcard", "tmp") \
                    and v not in self.repl:
                self.repl[v] = "file_%d" % (len(self.repl) + 1)

    def walk(self, v):
        if isinstance(v, dict):
            return {k: ("<redacted>" if SENSITIVE_KEY.search(str(k))
                        and not isinstance(x, (dict, list, bool)) else self.walk(x))
                    for k, x in v.items()}
        if isinstance(v, list):
            return [self.walk(x) for x in v]
        return v

    def text(self, s):
        for old in sorted(self.repl, key=len, reverse=True):
            s = s.replace(old, self.repl[old])
        s = MAC_RE.sub("02:00:00:00:00:00", s)
        return IP_RE.sub("192.0.2.30", s)

    def json(self, obj):
        return json.loads(self.text(json.dumps(self.walk(obj), ensure_ascii=False)))


def collect_names(obj, scrub):
    """Find file names anywhere in PrusaLink responses."""
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k in ("name", "display_name", "path", "display_path", "file") and isinstance(v, str):
                scrub.add(v)
            else:
                collect_names(v, scrub)
    elif isinstance(obj, list):
        for x in obj:
            collect_names(x, scrub)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--host", required=True)
    ap.add_argument("--label", default="idle")
    ap.add_argument("--out")
    ap.add_argument("--api-key-file")
    ap.add_argument("--user")
    ap.add_argument("--poll-seconds", type=int, default=10)
    args = ap.parse_args()

    base = "http://%s" % args.host
    headers = {"User-Agent": "printvoyant-capture/" + VERSION}
    handlers = []
    auth_mode = "none"
    key = None
    if args.api_key_file:
        with open(os.path.expanduser(args.api_key_file)) as f:
            key = f.read().strip()
    key = key or os.environ.get("PRUSALINK_API_KEY")
    if key:
        headers["X-Api-Key"] = key
        auth_mode = "API key"
    elif args.user:
        mgr = urllib.request.HTTPPasswordMgrWithDefaultRealm()
        mgr.add_password(None, base, args.user, getpass.getpass("PrusaLink password: "))
        handlers.append(urllib.request.HTTPDigestAuthHandler(mgr))
        auth_mode = "digest"
    opener = urllib.request.build_opener(*handlers)

    def get(path, timeout=6):
        t0 = time.time()
        req = urllib.request.Request(base + path, headers=headers)
        try:
            with opener.open(req, timeout=timeout) as r:
                body = r.read()
                ct = r.headers.get("Content-Type", "")
                out = {"http_status": r.status, "content_type": ct,
                       "ms": round((time.time() - t0) * 1000)}
                if "json" in ct:
                    out["body"] = json.loads(body or b"null")
                else:
                    out["bytes"] = len(body)
                return out
        except urllib.error.HTTPError as e:
            return {"http_status": e.code, "www_authenticate": e.headers.get("WWW-Authenticate"),
                    "ms": round((time.time() - t0) * 1000)}
        except Exception as e:  # noqa: BLE001
            return {"error": "%s: %s" % (type(e).__name__, e)}

    # Unauthenticated probe: which auth does it ask for?
    req = urllib.request.Request(base + "/api/v1/status", headers={"User-Agent": headers["User-Agent"]})
    try:
        with urllib.request.urlopen(req, timeout=6) as r:
            noauth = {"http_status": r.status}
    except urllib.error.HTTPError as e:
        noauth = {"http_status": e.code, "www_authenticate": (e.headers.get("WWW-Authenticate") or "")[:60]}
    except Exception as e:  # noqa: BLE001
        sys.exit("Cannot reach PrusaLink at %s: %s" % (base, e))

    out = args.out or "capture-prusalink-%s-%s" % (args.label, dt.datetime.now().strftime("%Y%m%d-%H%M%S"))
    os.makedirs(out, exist_ok=True)
    scrub = Scrubber(args.host)
    raw = {"auth_probe": {"without_credentials": noauth, "used": auth_mode}}

    for name, path in ENDPOINTS.items():
        raw[name] = get(path)
        print("%-18s %s" % (name, raw[name].get("http_status") or raw[name].get("error")))
        if name in ("v1_job", "v1_status", "legacy_job", "v1_transfer"):
            collect_names(raw[name].get("body"), scrub)
    if raw["v1_status"].get("http_status") == 401:
        sys.exit("PrusaLink needs credentials: use --api-key-file, PRUSALINK_API_KEY or --user.")

    # Files on storage (first page only) and the current job's thumbnail.
    for st in ((raw["v1_storage"].get("body") or {}).get("storage_list") or []):
        p = st.get("path")
        if p:
            r = get("/api/v1/files%s" % urllib.parse.quote(p.rstrip("/") + "/"))
            collect_names((r.get("body") or {}).get("children"), scrub)
            raw.setdefault("v1_files", {})[p] = {"http_status": r.get("http_status"),
                                                 "count": len(((r.get("body") or {}).get("children")) or [])}
    job = raw["v1_job"].get("body") or {}
    thumb = ((job.get("file") or {}).get("refs") or {}).get("thumbnail")
    if thumb:
        raw["thumbnail_probe"] = get(thumb)

    # Poll status to see how it changes.
    polls = []
    end = time.time() + args.poll_seconds
    while time.time() < end:
        r = get("/api/v1/status")
        polls.append({"t": round(args.poll_seconds - (end - time.time()), 1), "ms": r.get("ms"),
                      "body": r.get("body")})
        time.sleep(2)
    raw["v1_status_poll_" + args.label] = polls

    ports = []
    for p in PORTS:
        try:
            with socket.create_connection((args.host, p), timeout=1.5):
                ports.append(p)
        except OSError:
            pass
    raw["open_ports"] = ports

    for name, data in raw.items():
        with open(os.path.join(out, name + ".json"), "w", encoding="utf-8") as f:
            json.dump(scrub.json(data), f, indent=1, ensure_ascii=False)
            f.write("\n")
    summary = scrub.text(make_summary(args, raw))
    with open(os.path.join(out, "summary.md"), "w", encoding="utf-8") as f:
        f.write(summary)
    print()
    print(summary)
    print("Wrote %s/ (scrubbed). Check it before sharing." % out)


def make_summary(args, raw):
    b = lambda n: raw.get(n, {}).get("body") or {}  # noqa: E731
    info, status, ver = b("v1_info"), b("v1_status"), b("api_version")
    pr = status.get("printer") or {}
    L = ["# PrusaLink capture: %s" % args.label, "",
         "Captured %s with capture_prusalink.py v%s." % (dt.datetime.now().strftime("%Y-%m-%d %H:%M"), VERSION),
         "", "## Printer", "",
         "- /api/version: %s" % json.dumps({k: ver.get(k) for k in ("api", "server", "text", "firmware", "original")}),
         "- /api/v1/info: %s" % json.dumps({k: info.get(k) for k in info if not SENSITIVE_KEY.search(k)})[:500],
         "- Auth without credentials: %s; used: %s" % (json.dumps(raw["auth_probe"]["without_credentials"]),
                                                        raw["auth_probe"]["used"]),
         "- Open ports: %s" % raw.get("open_ports"),
         "", "## Endpoints", "", "| Endpoint | HTTP | ms |", "|---|---|---|"]
    for name, path in ENDPOINTS.items():
        r = raw.get(name, {})
        L.append("| `%s` | %s | %s |" % (path, r.get("http_status") or r.get("error"), r.get("ms")))
    L += ["", "## Status", "", "- printer: `%s`" % json.dumps(pr),
          "- job: `%s`" % json.dumps(status.get("job")),
          "- storage: `%s`" % json.dumps(status.get("storage")),
          "- cameras: `%s`" % json.dumps(b("v1_cameras"))[:300]]
    polls = raw.get("v1_status_poll_" + args.label) or []
    if polls:
        L.append("- status poll: %d requests, response %s ms" % (
            len(polls), sorted(p["ms"] for p in polls if p["ms"] is not None)))
    if raw.get("thumbnail_probe"):
        L.append("- thumbnail: %s" % json.dumps({k: raw["thumbnail_probe"].get(k) for k in ("http_status", "content_type", "bytes")}))
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    main()
