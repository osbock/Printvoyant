# Help wanted: capture what your Klipper printer reports

Printvoyant shows Klipper printers through Moonraker, the API behind Fluidd
and Mainsail. Every maker sets it up a bit differently, especially cameras:
some list an MJPEG stream, some only WebRTC, some nothing at all. To make the
app work on printers we don't own, we need to see what yours reports.

**Any Klipper printer helps**: Creality K1/K2, Snapmaker U1, Voron, Sovol,
Elegoo, Qidi, Anker, a Raspberry Pi running Mainsail or Fluidd… It takes
about 10 minutes and is completely read-only.

Already captured: Snapmaker U1 on paxx12 and on stock firmware
([fixtures](../../test/fixtures/moonraker/)). The Creality K2 series is in
progress (SPEC §4.1.2).

## What the script does

[`tools/capture_moonraker.py`](../../tools/capture_moonraker.py) asks the
printer's Moonraker API what it reports, listens to its live status feed for
15 seconds, and checks which ports and camera URLs answer.

- It **only reads**. It sends no G-code, starts or stops nothing, and changes
  no settings. It never opens config files or logs.
- Camera images are **measured, not saved** (resolution, frame rate,
  bandwidth). No picture of your room leaves your computer.
- The output is **scrubbed**: IP and MAC addresses, serial numbers, tokens,
  UUIDs, host and user names, and your print file names are replaced with
  placeholders. Read it before sharing anyway.
- Python 3.8+ and nothing else (standard library only).

## You need

- A Klipper printer with Moonraker (if Fluidd or Mainsail opens in a
  browser, you have it), on the same network as your computer.
- Its IP address (printer screen network settings, or your router).
- Python 3 (`python3 --version`).

If Moonraker isn't on its usual port 7125, add `--port <port>`. If the web
interface isn't on port 80 (Creality K1/K2 use 4408), the script finds the
common ports by itself.

## Option A: let Claude do it

If you use Claude Code (or another Claude with a terminal), clone this repo,
open it in Claude, and paste this prompt with your printer filled in:

```text
I have a <PRINTER MAKE AND MODEL> (firmware <VERSION if known>) at
<PRINTER_IP>. Help me run the read-only capture in
docs/testing/capture-klipper-printer.md for the Printvoyant project.

1. Read docs/testing/capture-klipper-printer.md and
   tools/capture_moonraker.py first, and confirm to me that the script only
   reads from the printer.
2. Run: python3 tools/capture_moonraker.py --host <PRINTER_IP> --label idle
   If it says authentication is needed, stop and ask me for an API key or
   user name; never guess or search for credentials.
3. Do not send anything to the printer yourself: no G-code, no POST
   requests, no curl commands that change state. Only this script.
4. Read every file in the output folder and check for anything private
   the scrubber missed (my name, Wi-Fi name, serial numbers, addresses,
   print file names, account or cloud IDs). Fix it by hand if so, and
   tell me what you changed.
5. Fill in the "Report" section of the doc from summary.md, as a new file
   report.md in the output folder.
6. Tell me how to share it (section "Share the results"), but don't open
   an issue, pull request or upload anything until I say yes.
```

If you're about to start a print anyway, ask Claude to run it again during
the print with `--label printing`. If you pause a print yourself, a
`--label paused` run is useful too. Don't start or pause a print just for
this.

## Option B: run it yourself

```bash
git clone https://github.com/osbock/Printvoyant.git
```

```bash
cd Printvoyant
```

```bash
python3 tools/capture_moonraker.py --host 192.168.1.50 --label idle
```

Replace `192.168.1.50` with your printer's address. It prints a summary and
writes a folder `capture-idle-<date>-<time>/`. Optional extra runs:
`--label printing` during a print, `--label paused` while paused.

If Moonraker asks for a login, re-run with `MOONRAKER_API_KEY=<key>` in
front of the command, or `--user <name>` (it asks for the password and does
not save it).

The summary has a table of Snapmaker U1 objects: on other printers most of
them say **no**, which is expected.

## Check before sharing

Open `summary.md` and skim the `.json` files. Look for your name, Wi-Fi
name, serial numbers, account or cloud IDs, or print file names. Replace
anything you're not happy sharing.

## Share the results

Either:
- **Pull request** (preferred): copy the folder(s) to
  `test/fixtures/moonraker/<maker>_<model>_<firmware>/<label>/` (for
  example `creality_k2pro_stock/idle/`) and open a PR, or
- **Issue**: open an issue titled "Klipper capture: <maker> <model>", paste
  `report.md` or `summary.md`, and attach the folder as a zip.

## Report

Fill this in (Claude can do it from `summary.md`):

```markdown
### Klipper capture: <maker> <model>

- Printer make and model:
- Firmware (as shown on the printer, and whether it is stock or modded):
- Klipper `software_version`:
- Moonraker version / API version:
- Login needed? (access/info):
- WebSocket subscribe worked? (yes/no, errors):
- Toolheads / extruders reported:
- Chamber temperature object, if any:
- Filament or multi-material objects (AMS-like units), if any:
- Moonraker webcams listed (name, service, URLs), or "none":
- Camera URLs that answered (from the probe table):
- Open ports:
- Web interface (port and page title):
- How do you watch the camera today? (Fluidd/Mainsail, maker's app,
  slicer, a browser address…):
- Anything else odd:
- Labels captured: idle / printing / paused
```

## What we're trying to learn

1. Is Moonraker reachable without a login, and on which port?
2. Which objects carry temperatures (nozzles, bed, chamber) and filament
   information, so the app can show them?
3. Where is the camera on the network, and which protocol does it use
   (MJPEG, snapshot, WebRTC, RTSP, or only through the maker's app)?
4. Does the WebSocket status feed behave the same as on other printers?
