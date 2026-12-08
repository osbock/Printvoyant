# Help wanted: capture a Snapmaker U1 on stock firmware

Printvoyant's Klipper driver was built against a U1 running the community
**paxx12** firmware. We need to know what a U1 on **stock Snapmaker firmware**
exposes, so the app works for everyone. If you have a stock U1, this takes
about 10 minutes and is completely read-only.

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

- A Snapmaker U1 on **stock** firmware, on the same network as your computer.
- Its IP address (printer screen: Settings → Network, or your router).
- Python 3 (`python3 --version`).

## Option A: let Claude do it

If you use Claude Code (or another Claude with a terminal), clone this repo,
open it in Claude, and paste this prompt with your printer's address filled in:

```text
I have a Snapmaker U1 on stock firmware at <PRINTER_IP>. Help me run the
read-only capture in docs/testing/capture-snapmaker-u1-stock.md for the
Printvoyant project.

1. Read docs/testing/capture-snapmaker-u1-stock.md and
   tools/capture_moonraker.py first, and confirm to me that the script only
   reads from the printer.
2. Run: python3 tools/capture_moonraker.py --host <PRINTER_IP> --label idle
   --baseline test/fixtures/moonraker/snapmaker_u1_paxx12/printer_objects_list.json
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

If you're about to start a print anyway (ideally multi-colour), ask Claude to
run it again during the print with `--label printing`. If you pause a print
yourself on the printer screen, a `--label paused` run is useful too. Don't
pause a print just for this.

## Option B: run it yourself

```bash
git clone https://github.com/osbock/Printvoyant.git
```

```bash
cd Printvoyant
```

```bash
python3 tools/capture_moonraker.py --host 192.168.1.50 --label idle --baseline test/fixtures/moonraker/snapmaker_u1_paxx12/printer_objects_list.json
```

Replace `192.168.1.50` with your printer's address. It prints a summary and
writes a folder `capture-idle-<date>-<time>/`. Optional extra runs:
`--label printing` during a print, `--label paused` while paused.

If Moonraker asks for a login, re-run with `MOONRAKER_API_KEY=<key>` in
front of the command, or `--user <name>` (it asks for the password and does
not save it).

## Check before sharing

Open `summary.md` and skim the `.json` files. Look for your name, Wi-Fi
name, serial numbers, account or cloud IDs, or print file names. Replace
anything you're not happy sharing.

## Share the results

Either:
- **Pull request** (preferred): copy the folder(s) to
  `test/fixtures/moonraker/snapmaker_u1_stock/<label>/` and open a PR, or
- **Issue**: open an issue titled "U1 stock firmware capture", paste
  `report.md` or `summary.md`, and attach the folder as a zip.

## Report

Fill this in (Claude can do it from `summary.md`):

```markdown
### U1 stock firmware capture

- Firmware version shown on the printer screen:
- Klipper `software_version`:
- Moonraker version / API version:
- Login needed? (access/info):
- WebSocket subscribe worked? (yes/no, errors):
- U1 objects missing compared with paxx12 (Objects table "no" rows and
  "Only in baseline"):
- Objects only on stock ("Only here"):
- Filament colours reported (`print_task_config`)? (yes/no):
- Moonraker webcams listed (name, service, URLs), or "none":
- Camera URLs that answered (from the probe table):
- Open ports:
- Web page on port 80 (title):
- Does the Snapmaker app show a live camera for this printer? (yes/no)
- Anything else odd:
- Labels captured: idle / printing / paused
```

## What we're trying to learn

1. Is Moonraker reachable without a login on stock, as on paxx12?
2. Are the U1-specific objects (`print_task_config`, `filament_feed`,
   `filament_detect`, `temperature_sensor cavity`, `led cavity_led`) the
   same, so filament colours and chamber temperature work on stock?
3. Is there any LAN camera stream on stock, and where? (paxx12 adds
   camera-streamer on port 80; stock may have none, or only through the
   Snapmaker app or cloud.)
4. Does the WebSocket status feed behave the same?
