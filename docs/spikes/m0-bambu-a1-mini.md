# M0 spike: Bambu Lab A1 mini in LAN mode

Date: 2026-12-07. Read-only: MQTT subscribe plus the read-only `pushall`
and `get_version` requests, the port-6000 camera stream, port checks and
listening for SSDP. No print, light or G-code commands.
Printer was **idle**. Captured with
[`tools/capture_bambu.py`](../../tools/capture_bambu.py); fixtures in
[`test/fixtures/bambu/a1_mini/`](../../test/fixtures/bambu/a1_mini/).

## Printer

| Item | Result |
|---|---|
| Model | Bambu Lab A1 mini (SSDP model code `N1`) |
| Firmware | `01.08.01.00` (ota); esp32 `01.16.41.96`, mc `00.00.34.17`, th `00.01.07.73`, AMS lite `00.00.08.15` |
| Open TCP ports | 990 (FTPS), 6000 (camera), 8883 (MQTT). 322 (RTSPS) closed, as expected on A1. |
| TLS | TLS 1.2, ECDHE-RSA-AES256-GCM-SHA384, cert CN = serial (so the serial needs no typing) |
| Mode (SSDP) | `DevConnect: lan`, `DevBind: free`, `Devseclink: secure` |

## MQTT

- Login `bblp` + access code works; subscribe to `device/<serial>/report`.
- `pushall` returns a full `print.push_status` with 64 fields; after that
  the printer sends **deltas only, about every 2 s** (`"msg": 1`), e.g.
  `{"print":{"bed_temper":19.81,"command":"push_status","msg":1}}`. The
  driver must merge deltas into the last full state (same as Moonraker).
- `get_version` answers with all modules, product name and versions.
- **Developer Mode is on** (owner confirmed, R18). Not probed by the
  capture, since checking it needs a command that changes printer state;
  `print3d` already starts prints on this printer over MQTT.

## Status mapping (`print` report → `PrinterStatus`)

| PrinterStatus | Source |
|---|---|
| state | `gcode_state`: `IDLE`, `PREPARE`, `SLICING`, `RUNNING`, `PAUSE`, `FINISH`, `FAILED` |
| job.fileName | `subtask_name` (and `gcode_file`) |
| job.progress | `mc_percent` (0 to 100) |
| job.remaining | `mc_remaining_time` (minutes) |
| layers | `layer_num` / `total_layer_num` |
| stage | `mc_print_stage`, `stg_cur` (calibration, heating… for a status line) |
| temps | `nozzle_temper` / `nozzle_target_temper`, `bed_temper` / `bed_target_temper` |
| chamber | `chamber_temper` reads **5** on the A1 mini, which has no chamber sensor. Hide it on A1/A1 mini/P1P (by model). |
| errors | `print_error` (non-zero = error code), `hms` list (HMS codes → text table in app) |
| fans | `cooling_fan_speed`, `heatbreak_fan_speed`, `big_fan1_speed`, `big_fan2_speed` |
| speed | `spd_lvl` (1 silent, 2 standard, 3 sport, 4 ludicrous), `spd_mag` |
| light | `lights_report` (`chamber_light` on/off) |
| filament | `ams.ams[].tray[]` (`tray_type`, `tray_color` RRGGBBAA, empty slots have no type) and `vt_tray` (external spool). AMS lite slot 1 and the external spool were loaded. |
| other | `sdcard`, `wifi_signal`, `nozzle_diameter`, `nozzle_type`, `ipcam`, `upgrade_state`, `xcam` |

## Camera (port 6000)

- TLS to port 6000, send the 80-byte auth packet
  (`<IIII` `0x40, 0x3000, 0, 0` + `bblp` and the access code, each padded
  to 32 bytes), then frames arrive as a 16-byte header (payload length in
  the first 3 bytes, little-endian) followed by one JPEG. Confirmed.
- **1680×1080 JPEG, ~175 KB per frame, about 0.46 fps** (one frame every
  ~2.2 s) while idle, ~83 KB/s. First frame after ~2.3 s.
- **(verify)** whether the frame rate goes up while printing. Even if not,
  this is a "slow live view", so the UI must not look frozen: show the age
  of the last frame.
- `ipcam`: `resolution 1080p`, `timelapse disable`, `ipcam_record disable`,
  `tutk_server disable` (cloud relay off).
- Bandwidth is low enough that the Bambu camera can stream on mobile data.

## Discovery

SSDP `NOTIFY` packets arrive on **UDP 2021** (heard within 40 s), with
`USN` = serial, `DevModel` (`N1` = A1 mini), `DevName` (user's name for the
printer), `DevVersion`, `DevConnect` (`lan`/`cloud`), `DevBind`. Enough to
pre-fill the add-printer form: the user only types the access code. Note
that Bambu Studio or OrcaSlicer running on the same machine may hold port
2021; on a phone that is not an issue.

## Still to do on the A1 mini
- Capture `--label printing` (and paused if it happens): stage values,
  layer counts, camera frame rate while printing.
- Thumbnails via FTPS (port 990) for v1.1.
- Test pause/resume/stop in M3 (not in M0).

## X1 Carbon (M2, 2026-12-07)

Checked from the app on the user's X1 Carbon (product name
"Bambu Lab X1-Carbon", SSDP model code BL-P001):
- Ports 322 (RTSPS), 990, 6000 and 8883 open; one certificate (CN = serial)
  on 322 and 8883, so the MQTT pin covers the camera.
- Camera: `rtsps://bblp:<access code>@host:322/streaming/live/1`, H.264
  1168×720, ~0.9 Mbit/s, no audio. Needs LAN Mode Liveview on.
- Android: libmpv's MediaCodec decoder fails without a surface ("Could not
  open codec"), then software decoding works; that error is not fatal.
- Current X1 firmware sends no `chamber_temper`; the chamber is
  `device.ctc.info.temp` (also `device.bed.info.temp`,
  `device.extruder.info[].temp`). A1/P1 send a dummy `chamber_temper: 5`.
- Two AMS units + external spool = nine filament slots.
