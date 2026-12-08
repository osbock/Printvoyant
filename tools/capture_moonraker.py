#!/usr/bin/env python3
"""Read-only capture of what a Klipper/Moonraker printer exposes, for
Printvoyant driver development (written for the Snapmaker U1 on stock
firmware, but works on any Moonraker printer).

It only READS: HTTP GETs, a WebSocket status subscription and TCP port
checks. It sends no G-code and changes nothing on the printer. Camera
images are measured (size, resolution, frame rate) but never saved.

Everything written to the output folder is scrubbed: IP addresses, MAC
addresses, UUIDs, serial numbers, tokens, host and user names, and print
file names are replaced. Still, read summary.md and skim the JSON before
sharing it.

Python 3.8+, standard library only.

Usage:
  python3 tools/capture_moonraker.py --host 192.168.1.50 --label idle
  python3 tools/capture_moonraker.py --host u1.local --label printing \\
      --baseline test/fixtures/moonraker/snapmaker_u1_paxx12/printer_objects_list.json

Auth (only if the printer requires it; the script tells you):
  MOONRAKER_API_KEY=... python3 tools/capture_moonraker.py --host ...
  python3 tools/capture_moonraker.py --host ... --user NAME   (asks for the password)
"""
import argparse
import base64
import datetime as dt
import getpass
import json
import os
import re
import socket
import struct
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

VERSION = "1"

# Objects we care about most for the U1 (from the paxx12 capture).
U1_OBJECTS = [
    "print_stats", "virtual_sdcard", "display_status", "pause_resume",
    "idle_timeout", "webhooks", "toolhead", "extruder", "extruder1",
    "extruder2", "extruder3", "heater_bed", "temperature_sensor cavity",
    "led cavity_led", "print_task_config", "filament_detect",
    "filament_feed left", "filament_feed right", "machine_state_manager",
    "exclude_object", "fan", "defect_detection", "purifier",
    "filament_motion_sensor e0_filament", "power_loss_check",
]
# Objects never queried: huge or may contain private configuration.
SKIP_QUERY = ("configfile", "gcode_macro ", "gcode")

WS_SUBSCRIBE = {
    "print_stats": None, "virtual_sdcard": ["progress", "is_active"],
    "display_status": None, "webhooks": None, "toolhead": ["extruder"],
    "heater_bed": None, "extruder": ["temperature", "target", "state"],
    "extruder1": ["temperature", "target", "state"],
    "extruder2": ["temperature", "target", "state"],
    "extruder3": ["temperature", "target", "state"],
    "temperature_sensor cavity": ["temperature"], "led cavity_led": None,
    "print_task_config": ["filament_type", "filament_color_rgba", "filament_exist"],
    "pause_resume": None, "idle_timeout": None, "machine_state_manager": None,
    "exclude_object": ["current_object"],
}

PORTS = [80, 443, 554, 1883, 1984, 4408, 4409, 7125, 8000, 8080, 8081,
         8443, 8554, 8883, 8888, 8889, 9000]
WEB_PATHS = [
    "/", "/webcam/", "/webcam/snapshot.jpg", "/webcam/stream.mjpg",
    "/webcam/?action=snapshot", "/webcam/?action=stream", "/webcam/webrtc",
    "/webcam/stream.h264", "/webcam2/", "/screen/", "/screen/snapshot",
    "/snapshot.jpg", "/stream", "/stream.mjpg",
]

# ---------------------------------------------------------------- scrubbing

SENSITIVE_KEY = re.compile(
    r"(serial|^sn$|_sn$|^sn_|token|secret|passw|api_?key|^key$|mac_?addr|^mac$"
    r"|ssid|email|^user(name)?$|hostname|ip_?addr|^address$|device_?id|cloud"
    r"|^uid$|uuid|card_uid|^owner|account)", re.I)
IP_RE = re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b")
IP6_RE = re.compile(r"\b(?:[0-9a-fA-F]{1,4}:){3,7}[0-9a-fA-F]{1,4}\b")
MAC_RE = re.compile(r"\b(?:[0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}\b")
UUID_RE = re.compile(r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-"
                     r"[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b")
LONGHEX_RE = re.compile(r"\b[0-9a-fA-F]{20,}\b")


class Scrubber:
    def __init__(self, host):
        self.host = host
        self.names = {}  # private string -> placeholder

    def add_file(self, path):
        """Remember a print/timelapse file name so it gets replaced."""
        if not isinstance(path, str) or not path:
            return
        stem = os.path.basename(path)
        stem = re.sub(r"(-\d+x\d+)?\.(gcode|bgcode|png|jpg|jpeg|mp4|3mf)$", "",
                      stem, flags=re.I)
        if len(stem) >= 3 and stem not in self.names:
            self.names[stem] = "file_%d" % (len(self.names) + 1)

    def add_name(self, name):
        if isinstance(name, str) and len(name) >= 3 and name not in self.names:
            self.names[name] = "object_%d" % (len(self.names) + 1)

    def _walk(self, v):
        if isinstance(v, dict):
            return {k: ("<redacted>" if SENSITIVE_KEY.search(str(k))
                        and not isinstance(v[k], (dict, list, bool))
                        else self._walk(v[k])) for k in v}
        if isinstance(v, list):
            return [self._walk(x) for x in v]
        return v

    def text(self, s):
        if self.host:
            s = s.replace(self.host, "printer.example")
        for old in sorted(self.names, key=len, reverse=True):
            s = s.replace(old, self.names[old])
        s = IP_RE.sub("192.0.2.10", s)
        s = MAC_RE.sub("02:00:00:00:00:00", s)
        s = UUID_RE.sub("00000000-0000-4000-8000-000000000000", s)
        s = LONGHEX_RE.sub("<hex>", s)
        s = IP6_RE.sub("2001:db8::10", s)
        return s

    def json(self, obj):
        return json.loads(self.text(json.dumps(self._walk(obj), ensure_ascii=False)))


# ---------------------------------------------------------------- http

class Http:
    def __init__(self, host, port, headers):
        self.base = "http://%s:%d" % (host, port)
        self.headers = headers

    def get(self, path, timeout=6):
        """Return (status, json_or_None, error_text)."""
        req = urllib.request.Request(self.base + path, headers=self.headers)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                body = r.read()
                return r.status, json.loads(body.decode("utf-8")), None
        except urllib.error.HTTPError as e:
            return e.code, None, e.read()[:300].decode("utf-8", "replace")
        except Exception as e:  # noqa: BLE001 - report everything
            return None, None, "%s: %s" % (type(e).__name__, e)


def probe_url(url, headers, seconds=3.0, max_bytes=8_000_000):
    """GET a URL for up to `seconds`; describe it without keeping the bytes."""
    info = {"url_path": urllib.parse.urlsplit(url).path +
            (("?" + urllib.parse.urlsplit(url).query) if urllib.parse.urlsplit(url).query else "")}
    req = urllib.request.Request(url, headers=headers)
    t0 = time.time()
    try:
        r = urllib.request.urlopen(req, timeout=5)
    except urllib.error.HTTPError as e:
        info.update(status=e.code, content_type=e.headers.get("Content-Type"))
        return info
    except Exception as e:  # noqa: BLE001
        info["error"] = "%s: %s" % (type(e).__name__, e)
        return info
    ctype = r.headers.get("Content-Type") or ""
    info.update(status=r.status, content_type=ctype)
    data = bytearray()
    try:
        while time.time() - t0 < seconds and len(data) < max_bytes:
            chunk = r.read(65536)
            if not chunk:
                break
            data += chunk
            if "multipart" not in ctype and "h264" not in ctype \
                    and "octet-stream" not in ctype and len(data) > 2_000_000:
                break
    except Exception as e:  # noqa: BLE001 - timeouts on streams are normal
        info["read_note"] = type(e).__name__
    finally:
        r.close()
    elapsed = max(time.time() - t0, 0.001)
    info["bytes"] = len(data)
    if "multipart" in ctype or "h264" in ctype or "octet-stream" in ctype:
        frames = data.count(b"\xff\xd8\xff")
        info.update(seconds=round(elapsed, 1), kbytes_per_s=round(len(data) / elapsed / 1024),
                    jpeg_frames=frames, fps=round(frames / elapsed, 1))
        first = data.find(b"\xff\xd8\xff")
        if first >= 0:
            info["frame_size"] = jpeg_size(bytes(data[first:first + 300000]))
    elif "jpeg" in ctype:
        info["image_size"] = jpeg_size(bytes(data))
    elif "png" in ctype and data[:8] == b"\x89PNG\r\n\x1a\n":
        info["image_size"] = list(struct.unpack(">II", bytes(data[16:24])))
    elif "html" in ctype:
        html = data.decode("utf-8", "replace")
        m = re.search(r"<title>(.*?)</title>", html, re.I | re.S)
        info["title"] = m.group(1).strip()[:100] if m else None
        links = sorted(set(re.findall(r'(?:href|src)="([^"#:]{1,80})"', html)))
        info["relative_links"] = [l for l in links if not l.startswith("//")][:40]
        info["mentions"] = sorted(set(re.findall(
            r"(webrtc|whep|mjpeg|mjpg|h264|rtsp|hls|camera-streamer|ustreamer|"
            r"go2rtc|crowsnest|fluidd|mainsail|snapmaker|paxx12)", html, re.I)))[:20]
    return info


def jpeg_size(b):
    i = 2
    while i + 9 < len(b):
        if b[i] != 0xFF:
            i += 1
            continue
        marker = b[i + 1]
        if marker in (0xC0, 0xC1, 0xC2):
            h, w = struct.unpack(">HH", b[i + 5:i + 9])
            return [w, h]
        seg = struct.unpack(">H", b[i + 2:i + 4])[0]
        i += 2 + seg
    return None


def open_ports(host, ports):
    found = []
    for p in ports:
        try:
            with socket.create_connection((host, p), timeout=1.0):
                found.append(p)
        except OSError:
            pass
    return found


# ---------------------------------------------------------------- websocket

class WebSocket:
    """Just enough of RFC 6455 for Moonraker's JSON-RPC (text frames)."""

    def __init__(self, host, port, headers, path="/websocket"):
        self.sock = socket.create_connection((host, port), timeout=5)
        key = base64.b64encode(os.urandom(16)).decode()
        lines = ["GET %s HTTP/1.1" % path, "Host: %s:%d" % (host, port),
                 "Upgrade: websocket", "Connection: Upgrade",
                 "Sec-WebSocket-Key: " + key, "Sec-WebSocket-Version: 13"]
        lines += ["%s: %s" % kv for kv in headers.items()]
        self.sock.sendall(("\r\n".join(lines) + "\r\n\r\n").encode())
        self.buf = b""
        while b"\r\n\r\n" not in self.buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise ConnectionError("closed during handshake")
            self.buf += chunk
        head, self.buf = self.buf.split(b"\r\n\r\n", 1)
        status = head.split(b"\r\n", 1)[0].decode("latin-1")
        if " 101 " not in status + " ":
            raise ConnectionError("handshake failed: " + status)

    def _need(self, n):
        while len(self.buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise ConnectionError("closed")
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def _send_frame(self, opcode, payload):
        mask = os.urandom(4)
        n = len(payload)
        hdr = bytes([0x80 | opcode])
        if n < 126:
            hdr += bytes([0x80 | n])
        elif n < 65536:
            hdr += bytes([0x80 | 126]) + struct.pack(">H", n)
        else:
            hdr += bytes([0x80 | 127]) + struct.pack(">Q", n)
        body = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        self.sock.sendall(hdr + mask + body)

    def send(self, obj):
        self._send_frame(0x1, json.dumps(obj).encode())

    def recv(self):
        """Next complete text message as a str (handles fragments and pings)."""
        parts = []
        while True:
            b0, b1 = self._need(2)
            opcode, n = b0 & 0x0F, b1 & 0x7F
            if n == 126:
                n = struct.unpack(">H", self._need(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self._need(8))[0]
            mask = self._need(4) if b1 & 0x80 else None
            payload = self._need(n)
            if mask:
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
            if opcode == 0x9:
                self._send_frame(0xA, payload)
                continue
            if opcode == 0x8:
                raise ConnectionError("server closed websocket")
            if opcode in (0x1, 0x0):
                parts.append(payload)
                if b0 & 0x80:
                    return b"".join(parts).decode("utf-8")

    def close(self):
        try:
            self._send_frame(0x8, b"")
        except OSError:
            pass
        self.sock.close()


def capture_websocket(host, port, headers, objects, seconds, max_messages=200):
    result = {"ok": False, "messages": [], "counts": {}}
    try:
        ws = WebSocket(host, port, headers)
    except Exception as e:  # noqa: BLE001
        result["error"] = "%s: %s" % (type(e).__name__, e)
        return result
    try:
        ws.send({"jsonrpc": "2.0", "id": 1, "method": "server.connection.identify",
                 "params": {"client_name": "printvoyant-capture", "version": VERSION,
                            "type": "other",
                            "url": "https://github.com/osbock/Printvoyant"}})
        ws.send({"jsonrpc": "2.0", "id": 2, "method": "printer.objects.subscribe",
                 "params": {"objects": objects}})
        ws.sock.settimeout(1.0)
        end = time.time() + seconds
        while time.time() < end:
            try:
                msg = json.loads(ws.recv())
            except socket.timeout:
                continue
            key = msg.get("method") or ("response_%s" % msg.get("id"))
            result["counts"][key] = result["counts"].get(key, 0) + 1
            if msg.get("method") != "notify_proc_stat_update":
                result["messages"].append(msg)
        result["ok"] = any(m.get("id") == 2 and "result" in m for m in result["messages"])
        errs = [m for m in result["messages"] if "error" in m]
        if errs:
            result["errors"] = errs
    except Exception as e:  # noqa: BLE001
        result["error"] = "%s: %s" % (type(e).__name__, e)
    finally:
        ws.close()
    result["messages"] = result["messages"][:max_messages]
    return result


# ---------------------------------------------------------------- main

def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--host", required=True, help="printer IP or host name")
    ap.add_argument("--port", type=int, default=7125, help="Moonraker port (7125)")
    ap.add_argument("--web-port", type=int, default=80, help="web server port (80)")
    ap.add_argument("--label", default="idle",
                    help="printer state while capturing: idle, printing, paused, error...")
    ap.add_argument("--out", help="output folder (default: capture-<label>-<time>)")
    ap.add_argument("--user", help="Moonraker user name, if login is required")
    ap.add_argument("--baseline", help="printer_objects_list.json to compare against")
    ap.add_argument("--ws-seconds", type=int, default=15)
    ap.add_argument("--ws-max-messages", type=int, default=200)
    ap.add_argument("--no-websocket", action="store_true")
    ap.add_argument("--no-camera", action="store_true")
    args = ap.parse_args()

    host = args.host
    out = args.out or "capture-%s-%s" % (args.label, dt.datetime.now().strftime("%Y%m%d-%H%M%S"))
    os.makedirs(out, exist_ok=True)
    scrub = Scrubber(host)
    notes = []
    raw = {}

    def log(msg):
        print(msg, flush=True)

    # --- auth
    headers = {"User-Agent": "printvoyant-capture/" + VERSION}
    api = Http(host, args.port, headers)
    st, access, err = api.get("/access/info")
    auth_mode = "none needed"
    if os.environ.get("MOONRAKER_API_KEY"):
        headers["X-Api-Key"] = os.environ["MOONRAKER_API_KEY"]
        auth_mode = "API key"
    elif args.user:
        pw = getpass.getpass("Moonraker password for %s: " % args.user)
        req = urllib.request.Request(
            api.base + "/access/login", method="POST",
            data=json.dumps({"username": args.user, "password": pw, "source": "moonraker"}).encode(),
            headers={"Content-Type": "application/json", **headers})
        try:
            tok = json.load(urllib.request.urlopen(req, timeout=6))["result"]["token"]
            headers["Authorization"] = "Bearer " + tok
            auth_mode = "user login"
        except Exception as e:  # noqa: BLE001
            sys.exit("Login failed: %s" % e)
    raw["access_info"] = {"http_status": st, "body": access, "error": err}
    log("access/info: HTTP %s" % st)

    st, info, err = api.get("/server/info")
    if st in (401, 403):
        sys.exit("Moonraker needs authentication (HTTP %s). Re-run with "
                 "MOONRAKER_API_KEY=<key> or --user <name>." % st)
    if st is None:
        sys.exit("Cannot reach Moonraker at %s: %s" % (api.base, err))

    # --- plain endpoints
    endpoints = {
        "server_info": "/server/info",
        "printer_info": "/printer/info",
        "printer_objects_list": "/printer/objects/list",
        "server_webcams_list": "/server/webcams/list",
        "server_files_roots": "/server/files/roots",
        "server_history_list": "/server/history/list?limit=3",
        "machine_system_info": "/machine/system_info",
    }
    for name, path in endpoints.items():
        st, body, err = api.get(path)
        raw[name] = body if st == 200 else {"http_status": st, "error": err}
        log("%-22s HTTP %s" % (name, st))

    # machine/system_info is full of host details: keep only what helps.
    si = (raw.get("machine_system_info") or {}).get("result", {}).get("system_info")
    if si:
        raw["machine_system_info"] = {"result": {"system_info": {
            "distribution": si.get("distribution"),
            "available_services": si.get("available_services"),
            "service_state": si.get("service_state"),
            "virtualization": si.get("virtualization"),
            "cpu_info": {k: (si.get("cpu_info") or {}).get(k)
                         for k in ("cpu_count", "bits", "processor", "model")},
        }}}

    objects = (raw.get("printer_objects_list") or {}).get("result", {}).get("objects", [])

    # --- query every object except macros/config, in chunks
    status = {}
    to_query = [o for o in objects if not o.startswith(SKIP_QUERY) or o in ("gcode_move",)]
    to_query = [o for o in to_query if o not in ("configfile",)]
    for i in range(0, len(to_query), 25):
        chunk = to_query[i:i + 25]
        q = "&".join(urllib.parse.quote(o) for o in chunk)
        st, body, err = api.get("/printer/objects/query?" + q)
        if st == 200:
            status.update(body["result"]["status"])
        else:
            notes.append("objects query failed for %s: HTTP %s %s" % (chunk, st, err))
    raw["printer_objects_query_" + args.label] = {"result": {"status": status}}
    log("queried %d objects" % len(status))

    # --- file names to scrub, current/last file metadata
    ps = status.get("print_stats", {})
    scrub.add_file(ps.get("filename"))
    scrub.add_file((status.get("virtual_sdcard") or {}).get("file_path"))
    for o in (status.get("exclude_object") or {}).get("objects", []):
        scrub.add_name(o.get("name"))
    jobs = ((raw.get("server_history_list") or {}).get("result") or {}).get("jobs", [])
    for j in jobs:
        scrub.add_file(j.get("filename"))
    roots = [r.get("name") for r in ((raw.get("server_files_roots") or {}).get("result") or [])]
    for root in roots:
        if root in ("config", "logs"):
            continue  # never touch config files or logs
        st, body, err = api.get("/server/files/list?root=" + urllib.parse.quote(root))
        files = body.get("result", []) if st == 200 else []
        for f in files:
            scrub.add_file(f.get("path"))
        exts = {}
        for f in files:
            e = os.path.splitext(f.get("path", ""))[1].lower() or "(none)"
            exts[e] = exts.get(e, 0) + 1
        raw.setdefault("server_files_summary", {})[root] = {
            "http_status": st, "count": len(files), "extensions": exts}
    last_file = ps.get("filename") or (jobs[0].get("filename") if jobs else None)
    if last_file:
        st, body, err = api.get("/server/files/metadata?filename=" + urllib.parse.quote(last_file))
        raw["server_files_metadata"] = body if st == 200 else {"http_status": st, "error": err}
        thumbs = ((body or {}).get("result") or {}).get("thumbnails") or []
        for t in thumbs:
            scrub.add_file(t.get("relative_path"))
        if thumbs and not args.no_camera:
            rel = os.path.dirname(last_file)
            path = "/server/files/gcodes/" + urllib.parse.quote(
                (rel + "/" if rel else "") + thumbs[-1]["relative_path"])
            raw["thumbnail_probe"] = probe_url(api.base + path, headers, 2)

    # --- websocket
    if not args.no_websocket:
        sub = {k: v for k, v in WS_SUBSCRIBE.items() if k in objects}
        log("websocket: listening %d s..." % args.ws_seconds)
        raw["websocket_subscribe_" + args.label] = capture_websocket(
            host, args.port, {k: v for k, v in headers.items() if k != "User-Agent"},
            sub, args.ws_seconds, args.ws_max_messages)

    # --- cameras and ports
    if not args.no_camera:
        log("checking ports and camera URLs...")
        ports = open_ports(host, PORTS)
        raw["open_ports"] = ports
        probes = {}
        web_ports = sorted({args.web_port, *[p for p in ports if p in (80, 4408, 4409, 8080, 8081, 8000, 8888, 9000, 1984)]})
        for p in web_ports:
            if p not in ports:
                continue
            base = "http://%s:%d" % (host, p)
            paths = WEB_PATHS if p == args.web_port else ["/"]
            for path in paths:
                probes["%d %s" % (p, path)] = probe_url(base + path, headers, 3)
        cams = ((raw.get("server_webcams_list") or {}).get("result") or {}).get("webcams", [])
        for c in cams:
            for key in ("stream_url", "snapshot_url"):
                u = c.get(key)
                if not u:
                    continue
                targets = [u] if u.startswith("http") else \
                    ["http://%s:%d%s" % (host, args.web_port, u), "http://%s:%d%s" % (host, args.port, u)]
                for t in targets:
                    probes["webcam %s %s %s" % (c.get("name"), key, t)] = probe_url(t, headers, 3)
        raw["camera_probes"] = probes

    # --- write scrubbed files
    for name, data in raw.items():
        with open(os.path.join(out, name + ".json"), "w", encoding="utf-8") as f:
            json.dump(scrub.json(data), f, indent=1, ensure_ascii=False)
            f.write("\n")

    summary = scrub.text(make_summary(args, auth_mode, raw, status, objects, notes))
    with open(os.path.join(out, "summary.md"), "w", encoding="utf-8") as f:
        f.write(summary)
    print()
    print(summary)
    print("Wrote %s/ (scrubbed). Check it before sharing." % out)


def make_summary(args, auth_mode, raw, status, objects, notes):
    g = lambda name: (raw.get(name) or {}).get("result") or {}  # noqa: E731
    si, pi = g("server_info"), g("printer_info")
    L = ["# Moonraker capture: %s" % args.label, "",
         "Captured %s with capture_moonraker.py v%s." % (
             dt.datetime.now().strftime("%Y-%m-%d %H:%M"), VERSION), "",
         "## Versions", "",
         "- Klipper software_version: `%s`" % pi.get("software_version"),
         "- Moonraker: `%s`, API `%s`" % (si.get("moonraker_version"), si.get("api_version_string")),
         "- Klippy state: `%s`" % pi.get("state"),
         "- Moonraker components: %s" % ", ".join(si.get("components", [])),
         "", "## Auth", "",
         "- access/info: `%s`" % json.dumps((raw.get("access_info") or {}).get("body", {}).get("result")),
         "- Used: %s" % auth_mode, ""]

    L += ["## Objects", "", "%d objects reported." % len(objects), "",
          "| U1 object | Present |", "|---|---|"]
    for o in U1_OBJECTS:
        L.append("| `%s` | %s |" % (o, "yes" if o in objects else "**no**"))
    if args.baseline:
        try:
            base = set(json.load(open(args.baseline))["result"]["objects"])
            mine = set(objects)
            strip = lambda s: {o for o in s if not o.startswith("gcode_macro ")}  # noqa: E731
            L += ["", "Compared with `%s` (macros ignored):" % os.path.basename(args.baseline), "",
                  "- Only here: %s" % (", ".join("`%s`" % o for o in sorted(strip(mine - base))) or "none"),
                  "- Only in baseline: %s" % (", ".join("`%s`" % o for o in sorted(strip(base - mine))) or "none")]
        except Exception as e:  # noqa: BLE001
            L.append("Baseline compare failed: %s" % e)

    ps = status.get("print_stats", {})
    L += ["", "## Print state", "",
          "- print_stats.state: `%s`, info: `%s`" % (ps.get("state"), json.dumps(ps.get("info"))),
          "- active tool: `%s`" % status.get("toolhead", {}).get("extruder")]
    temps = ["%s %s/%s" % (k, v.get("temperature"), v.get("target", "-")) for k, v in status.items()
             if isinstance(v, dict) and v.get("temperature") is not None
             and not k.startswith(("tmc", "mcu"))]
    L.append("- temperatures: %s" % ", ".join(temps))
    ptc = status.get("print_task_config")
    if ptc:
        L.append("- filament (print_task_config): " + ", ".join(
            "T%d %s %s%s" % (i, t, c, "" if e else " (empty)") for i, (t, c, e) in enumerate(
                zip(ptc.get("filament_type", []), ptc.get("filament_color_rgba", []),
                    ptc.get("filament_exist", [])))))
    else:
        L.append("- filament: no `print_task_config`")

    ws = raw.get("websocket_subscribe_" + args.label)
    if ws:
        L += ["", "## WebSocket", "",
              "- subscribe ok: %s, message counts: %s" % (ws.get("ok"), json.dumps(ws.get("counts")))]
        if ws.get("error") or ws.get("errors"):
            L.append("- errors: `%s`" % json.dumps(ws.get("error") or ws.get("errors"))[:300])

    cams = g("server_webcams_list").get("webcams")
    L += ["", "## Cameras", ""]
    if cams is None:
        L.append("- server/webcams/list failed: `%s`" % json.dumps(raw.get("server_webcams_list"))[:200])
    elif not cams:
        L.append("- Moonraker reports **no webcams**.")
    for c in cams or []:
        L.append("- `%s`: service `%s`, stream `%s`, snapshot `%s`" % (
            c.get("name"), c.get("service"), c.get("stream_url"), c.get("snapshot_url")))
    if "open_ports" in raw:
        L += ["- open ports: %s" % raw["open_ports"], "", "| Probe | Result |", "|---|---|"]
        for k, v in raw.get("camera_probes", {}).items():
            if v.get("status") == 404 or v.get("error"):
                continue
            bits = [str(v.get("status")), v.get("content_type") or ""]
            for key in ("image_size", "frame_size", "fps", "kbytes_per_s", "title"):
                if v.get(key) is not None:
                    bits.append("%s=%s" % (key, v[key]))
            L.append("| `%s` | %s |" % (k, " ".join(bits)))
        L.append("")
        L.append("(404s and unreachable URLs are left out here; see camera_probes.json.)")
    fs = raw.get("server_files_summary")
    if fs:
        L += ["", "## File roots", ""] + ["- `%s`: %s" % (k, json.dumps(v)) for k, v in fs.items()]
    if notes:
        L += ["", "## Notes", ""] + ["- " + n for n in notes]
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    main()
