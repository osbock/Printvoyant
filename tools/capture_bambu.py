#!/usr/bin/env python3
"""Read-only capture of what a Bambu Lab printer exposes in LAN mode, for
Printvoyant driver development.

It only READS:
- MQTT (TLS, port 8883): subscribes to the printer's report topic and sends
  the two read-only requests `pushall` (full state) and `get_version`
  (firmware/module versions). No print, light, fan or G-code commands.
- Camera: on A1/P1 printers, connects to the JPEG stream on port 6000 for a
  few seconds and measures it. Frames are not saved unless --save-frame.
- Port checks, and listening for the printer's SSDP broadcast (UDP 2021).

Output is scrubbed: serial numbers, IP addresses, the printer's name, IDs,
tray/tag UIDs and print file names are replaced. Check it before sharing.

The access code is read from --access-code-file, the BAMBU_ACCESS_CODE
environment variable, or a prompt. It is never printed or written out.

Python 3.8+, standard library only.

Usage:
  python3 tools/capture_bambu.py --host 192.168.1.60 --label idle
"""
import argparse
import datetime as dt
import getpass
import json
import os
import re
import socket
import ssl
import struct
import sys
import time

VERSION = "1"
USER = "bblp"
PORTS = [322, 990, 2021, 6000, 8883]

# ---------------------------------------------------------------- tls/mqtt

def tls(host, port, timeout=8):
    # Bambu printers use certificates from Bambu's own CA; the app will pin
    # them (TOFU). For a capture we only read the serial from the cert.
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    raw = socket.create_connection((host, port), timeout=timeout)
    return ctx.wrap_socket(raw, server_hostname=host)


def cert_cn(der):
    out = None
    for m in re.finditer(rb"\x06\x03\x55\x04\x03[\x0c\x13]([\x01-\x7f])", der):
        out = der[m.end():m.end() + m[1][0]].decode("ascii", "replace")
    return out


def mqtt_str(s):
    b = s.encode()
    return struct.pack(">H", len(b)) + b


def mqtt_packet(kind, body):
    n, rl = len(body), b""
    while True:
        d, n = n % 128, n // 128
        rl += bytes([d | (0x80 if n else 0)])
        if not n:
            break
    return bytes([kind]) + rl + body


def read_exact(sock, n):
    buf = b""
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("printer closed the connection")
        buf += chunk
    return buf


def read_packet(sock):
    kind = read_exact(sock, 1)[0]
    n, mult = 0, 1
    while True:
        d = read_exact(sock, 1)[0]
        n += (d & 0x7F) * mult
        mult *= 128
        if not d & 0x80:
            break
    return kind, read_exact(sock, n)


def mqtt_capture(host, serial, code, seconds):
    res = {"connect": None, "messages": [], "counts": {}}
    s = tls(host, 8883)
    body = (mqtt_str("MQTT") + bytes([4, 0xC2]) + struct.pack(">H", 60)
            + mqtt_str("printvoyant-capture-%d" % os.getpid())
            + mqtt_str(USER) + mqtt_str(code))
    s.sendall(mqtt_packet(0x10, body))
    kind, data = read_packet(s)
    rc = data[1] if len(data) > 1 else None
    res["connect"] = {"packet": kind >> 4, "return_code": rc}
    if kind >> 4 != 2 or rc != 0:
        res["error"] = {4: "wrong access code", 5: "not authorised"}.get(rc, "refused (%s)" % rc)
        s.close()
        return res
    s.sendall(mqtt_packet(0x82, struct.pack(">H", 1)
                          + mqtt_str("device/%s/report" % serial) + b"\x00"))
    seq = [0]

    def publish(msg):
        seq[0] += 1
        for v in msg.values():
            v["sequence_id"] = str(seq[0])
        s.sendall(mqtt_packet(0x30, mqtt_str("device/%s/request" % serial)
                              + json.dumps(msg).encode()))

    publish({"pushing": {"command": "pushall"}})
    publish({"info": {"command": "get_version"}})
    t0 = time.time()
    end = t0 + seconds
    while time.time() < end:
        s.settimeout(max(0.1, end - time.time()))
        try:
            kind, data = read_packet(s)
        except (socket.timeout, TimeoutError):
            break
        if kind >> 4 == 9:
            res["suback"] = list(data[2:])
            continue
        if kind >> 4 != 3:
            continue
        tlen = struct.unpack(">H", data[:2])[0]
        payload = data[2 + tlen + (2 if kind & 0x06 else 0):]
        try:
            msg = json.loads(payload)
        except ValueError:
            res["counts"]["non_json"] = res["counts"].get("non_json", 0) + 1
            continue
        for top, v in msg.items():
            cmd = v.get("command") if isinstance(v, dict) else None
            key = "%s.%s" % (top, cmd)
            res["counts"][key] = res["counts"].get(key, 0) + 1
        res["messages"].append({"t": round(time.time() - t0, 2), "msg": msg})
    try:
        s.sendall(b"\xe0\x00")
        s.close()
    except OSError:
        pass
    return res


# ---------------------------------------------------------------- camera

def jpeg_size(b):
    i = 2
    while i + 9 < len(b):
        if b[i] != 0xFF:
            i += 1
            continue
        if b[i + 1] in (0xC0, 0xC1, 0xC2):
            h, w = struct.unpack(">HH", b[i + 5:i + 9])
            return [w, h]
        i += 2 + struct.unpack(">H", b[i + 2:i + 4])[0]
    return None


def camera_6000(host, code, seconds, save_frame=None):
    """A1/P1 camera: TLS on 6000, 80-byte auth, then 16-byte header + JPEG."""
    res = {}
    try:
        s = tls(host, 6000)
    except OSError as e:
        return {"error": "%s: %s" % (type(e).__name__, e)}
    auth = (struct.pack("<IIII", 0x40, 0x3000, 0, 0)
            + USER.encode().ljust(32, b"\0") + code.encode().ljust(32, b"\0"))
    s.sendall(auth)
    t0 = time.time()
    frames, total, first_at, sizes = 0, 0, None, []
    try:
        s.settimeout(5)
        while time.time() - t0 < seconds:
            hdr = read_exact(s, 16)
            n = int.from_bytes(hdr[0:3], "little")
            if n <= 0 or n > 5_000_000:
                res["bad_header"] = hdr.hex()
                break
            img = read_exact(s, n)
            if first_at is None:
                first_at = time.time() - t0
                res["header_sample"] = hdr.hex()
                res["starts_with_jpeg"] = img[:3] == b"\xff\xd8\xff"
                res["frame_size"] = jpeg_size(img)
                if save_frame:
                    with open(save_frame, "wb") as f:
                        f.write(img)
            frames += 1
            total += n
            sizes.append(n)
    except (socket.timeout, TimeoutError):
        res["note"] = "timed out waiting for a frame"
    except Exception as e:  # noqa: BLE001
        res["error"] = "%s: %s" % (type(e).__name__, e)
    finally:
        s.close()
    el = max(time.time() - t0, 0.001)
    res.update(frames=frames, seconds=round(el, 1), fps=round(frames / el, 2),
               kbytes_per_s=round(total / el / 1024),
               avg_kbytes_per_frame=round(total / max(frames, 1) / 1024, 1),
               first_frame_after_s=round(first_at, 2) if first_at else None)
    return res


# ---------------------------------------------------------------- discovery

def open_ports(host, ports):
    found = []
    for p in ports:
        if p == 2021:
            continue  # UDP, see ssdp_listen
        try:
            with socket.create_connection((host, p), timeout=1.5):
                found.append(p)
        except OSError:
            pass
    return found


def ssdp_listen(host, seconds):
    """Bambu printers broadcast SSDP NOTIFY packets to UDP 2021."""
    res = {"packets": []}
    try:
        u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        u.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        if hasattr(socket, "SO_REUSEPORT"):
            u.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
        u.bind(("", 2021))
    except OSError as e:
        return {"error": "can't listen on UDP 2021 (%s); is Bambu Studio or "
                         "OrcaSlicer running?" % e}
    u.settimeout(0.5)
    end = time.time() + seconds
    while time.time() < end:
        try:
            data, addr = u.recvfrom(4096)
        except socket.timeout:
            continue
        if addr[0] != host:
            continue
        res["packets"].append(data.decode("utf-8", "replace"))
        if len(res["packets"]) >= 2:
            break
    u.close()
    res["heard"] = bool(res["packets"])
    return res


# ---------------------------------------------------------------- scrubbing

SENSITIVE_KEY = re.compile(
    r"(^sn$|serial|token|secret|passw|access_?code|ssid|email|user_?id|"
    r"^uid$|uuid|tag_uid|tray_uuid|^ip$|^mask$|^mac$|dev_?name|"
    r"^(task|subtask|job|profile|project|model|design|plate)_id$)", re.I)
# Octets without leading zeros, so zero-padded firmware versions such as
# 01.07.00.00 are not mistaken for addresses.
_OCT = r"(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)"
IP_RE = re.compile(r"(?<![\d.])%s(?:\.%s){3}(?![\d.])" % (_OCT, _OCT))


class Scrubber:
    def __init__(self, host, serial):
        self.repl = {}
        if serial:
            self.repl[serial] = "SERIAL000000000"
        if host and not IP_RE.fullmatch(host):
            self.repl[host] = "printer.example"

    def add(self, s, prefix="file"):
        if isinstance(s, str) and len(s) >= 3 and s not in self.repl:
            base = re.sub(r"\.(gcode|3mf|gcode\.3mf)$", "", os.path.basename(s), flags=re.I)
            for v in {s, base}:
                if len(v) >= 3 and v not in self.repl:
                    self.repl[v] = "%s_%d" % (prefix, len(self.repl) + 1)

    def walk(self, v):
        if isinstance(v, dict):
            out = {}
            for k, x in v.items():
                if SENSITIVE_KEY.search(str(k)) and not isinstance(x, (dict, list, bool)):
                    out[k] = 0 if isinstance(x, (int, float)) else "<redacted>"
                else:
                    out[k] = self.walk(x)
            return out
        if isinstance(v, list):
            return [self.walk(x) for x in v]
        return v

    def text(self, s):
        for old in sorted(self.repl, key=len, reverse=True):
            s = s.replace(old, self.repl[old])
        # SSDP carries the user-chosen printer name.
        s = re.sub(r"(DevName\.bambu\.com:)[^\r\n\"\\]*", r"\1 <redacted>", s)
        return IP_RE.sub("192.0.2.20", s)

    def json(self, obj):
        return json.loads(self.text(json.dumps(self.walk(obj), ensure_ascii=False)))


# ---------------------------------------------------------------- main

def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--host", required=True)
    ap.add_argument("--label", default="idle")
    ap.add_argument("--out")
    ap.add_argument("--access-code-file")
    ap.add_argument("--mqtt-seconds", type=int, default=20)
    ap.add_argument("--camera-seconds", type=int, default=15)
    ap.add_argument("--ssdp-seconds", type=int, default=40)
    ap.add_argument("--save-frame", help="save one camera frame here (not scrubbed!)")
    ap.add_argument("--no-camera", action="store_true")
    args = ap.parse_args()

    if args.access_code_file:
        with open(os.path.expanduser(args.access_code_file)) as f:
            code = f.read().strip()
    else:
        code = os.environ.get("BAMBU_ACCESS_CODE") or getpass.getpass("LAN access code: ")
    if not code:
        sys.exit("no access code")

    out = args.out or "capture-bambu-%s-%s" % (args.label, dt.datetime.now().strftime("%Y%m%d-%H%M%S"))
    os.makedirs(out, exist_ok=True)
    raw = {}

    try:
        with tls(args.host, 8883, timeout=5) as s:
            serial = cert_cn(s.getpeercert(binary_form=True))
            raw["tls"] = {"cipher": s.cipher()[0], "version": s.version()}
    except OSError as e:
        sys.exit("can't reach %s:8883 (%s). Is the printer on and in LAN mode?" % (args.host, e))
    print("connected; serial read from the certificate (%d chars)" % len(serial or ""))
    scrub = Scrubber(args.host, serial)

    raw["open_ports"] = open_ports(args.host, PORTS)
    print("open TCP ports:", raw["open_ports"])

    print("MQTT: listening %d s..." % args.mqtt_seconds)
    mq = mqtt_capture(args.host, serial, code, args.mqtt_seconds)
    if mq.get("error"):
        sys.exit("MQTT login failed: %s. Check the access code and that LAN mode "
                 "(and Developer Mode on newer firmware) is on." % mq["error"])
    full = next((m["msg"]["print"] for m in mq["messages"]
                 if m["msg"].get("print", {}).get("command") == "push_status"
                 and "gcode_state" in m["msg"]["print"]), None)
    version = next((m["msg"]["info"] for m in mq["messages"]
                    if m["msg"].get("info", {}).get("command") == "get_version"), None)
    if full:
        scrub.add(full.get("subtask_name"))
        scrub.add(full.get("gcode_file"))
    raw["mqtt_pushall_" + args.label] = full
    raw["mqtt_get_version"] = version
    raw["mqtt_messages_" + args.label] = {"counts": mq["counts"], "messages": mq["messages"][:150]}

    model = None
    for mod in (version or {}).get("module", []):
        if mod.get("name") in ("ota",):
            raw["firmware"] = mod.get("sw_ver")
        if mod.get("product_name"):
            model = model or mod.get("product_name")

    if not args.no_camera:
        if 6000 in raw["open_ports"]:
            print("camera: reading port 6000 for %d s..." % args.camera_seconds)
            raw["camera_6000"] = camera_6000(args.host, code, args.camera_seconds, args.save_frame)
        else:
            raw["camera_6000"] = {"error": "port 6000 closed"}
        raw["camera_rtsps_322"] = {"port_open": 322 in raw["open_ports"]}
        if full and "ipcam" in full:
            raw["ipcam_settings"] = full["ipcam"]

    print("SSDP: listening up to %d s for the printer's broadcast..." % args.ssdp_seconds)
    raw["ssdp"] = ssdp_listen(args.host, args.ssdp_seconds)

    for name, data in raw.items():
        with open(os.path.join(out, name + ".json"), "w", encoding="utf-8") as f:
            json.dump(scrub.json(data), f, indent=1, ensure_ascii=False)
            f.write("\n")
    summary = scrub.text(make_summary(args, raw, full, version, model, mq))
    with open(os.path.join(out, "summary.md"), "w", encoding="utf-8") as f:
        f.write(summary)
    print()
    print(summary)
    print("Wrote %s/ (scrubbed). Check it before sharing." % out)


def make_summary(args, raw, full, version, model, mq):
    full = full or {}
    L = ["# Bambu LAN capture: %s" % args.label, "",
         "Captured %s with capture_bambu.py v%s." % (dt.datetime.now().strftime("%Y-%m-%d %H:%M"), VERSION),
         "", "## Printer", "",
         "- Model (from get_version): `%s`" % model,
         "- Firmware (ota module): `%s`" % raw.get("firmware"),
         "- Modules: %s" % ", ".join("`%s %s`" % (m.get("name"), m.get("sw_ver"))
                                       for m in (version or {}).get("module", [])),
         "- TLS: %s" % json.dumps(raw.get("tls")),
         "- Open TCP ports: %s" % raw.get("open_ports"),
         "", "## MQTT", "",
         "- Login: ok. Message counts in %ds: %s" % (args.mqtt_seconds, json.dumps(mq["counts"])),
         "- Full status (pushall) received: %s, %d top-level fields" % (bool(full), len(full)),
         "- get_version answered: %s" % bool(version),
         "", "## Status", ""]
    for k in ("gcode_state", "mc_percent", "mc_remaining_time", "layer_num", "total_layer_num",
              "nozzle_temper", "nozzle_target_temper", "bed_temper", "bed_target_temper",
              "chamber_temper", "print_error", "spd_lvl", "wifi_signal", "sdcard", "home_flag", "fun"):
        if k in full:
            L.append("- `%s`: `%s`" % (k, full[k]))
    lights = full.get("lights_report")
    if lights:
        L.append("- lights: %s" % json.dumps(lights))
    hms = full.get("hms")
    L.append("- HMS entries: %s" % (len(hms) if isinstance(hms, list) else hms))
    ams = (full.get("ams") or {}).get("ams") or []
    for unit in ams:
        for t in unit.get("tray", []):
            L.append("- AMS %s slot %s: %s #%s" % (unit.get("id"), t.get("id"),
                                                 t.get("tray_type") or "(empty)", (t.get("tray_color") or "")[:6]))
    vt = full.get("vt_tray") or {}
    if vt:
        L.append("- external spool: %s #%s" % (vt.get("tray_type") or "(empty)", (vt.get("tray_color") or "")[:6]))
    L += ["", "## Camera", ""]
    cam = raw.get("camera_6000")
    if cam:
        L.append("- port 6000 JPEG stream: %s" % json.dumps(cam))
    if "camera_rtsps_322" in raw:
        L.append("- RTSPS 322 open: %s" % raw["camera_rtsps_322"]["port_open"])
    if raw.get("ipcam_settings"):
        L.append("- ipcam settings: `%s`" % json.dumps(raw["ipcam_settings"]))
    s = raw.get("ssdp") or {}
    L += ["", "## Discovery (SSDP, UDP 2021)", "",
          "- heard: %s %s" % (s.get("heard"), s.get("error") or "")]
    for p in s.get("packets", [])[:1]:
        L += ["", "```", p.strip(), "```"]
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    main()
