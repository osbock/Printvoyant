# M0 spike: Snapmaker U1 over Moonraker

Date: 2026-12-07. Read-only probing only (HTTP GETs and a WebSocket
subscription); nothing was sent that changes printer state.
Printer was **idle** after a finished print; no printing / paused / error
states captured yet (see "Still to do").

Fixtures: [`test/fixtures/moonraker/snapmaker_u1_paxx12/`](../../test/fixtures/moonraker/snapmaker_u1_paxx12/),
scrubbed with [`tools/scrub_fixture.py`](../../tools/scrub_fixture.py).

## Firmware: not stock

`printer/info.software_version` is **`2.0.0-paxx12-24`**, which looks like
the community "paxx12" extended firmware rather than Snapmaker's stock build
(owner to confirm). Moonraker 2.0.0,
API 1.4.0. The camera endpoints below most likely come from that firmware.
**Open:** what a stock-firmware U1 exposes. Since the app is for other
users too, the driver must work when the webcam list is empty or different.

## Connection and auth

| Item | Result |
|---|---|
| Moonraker | `http://<host>:7125`, WebSocket `ws://<host>:7125/websocket` |
| Web server | nginx on port **80** serves `/webcam/…` and `/screen/…` |
| Auth | `access/info`: `login_required: false`, `trusted: true`. No key needed on the LAN. |
| Discovery | `zeroconf` component is loaded, but a 3 s mDNS browse for `_moonraker._tcp` found nothing. Manual entry for v1; maybe a port-7125 subnet scan later. |

**Design consequence:** webcam URLs from Moonraker are relative
(`/webcam/snapshot.jpg`) and are served on port 80, not on the API port.
The Moonraker driver needs a separate "web port" setting (default 80) to
resolve them.

## Status mapping (Moonraker object → `PrinterStatus`)

| PrinterStatus | Source |
|---|---|
| state | `print_stats.state` (`standby`, `printing`, `paused`, `complete`, `cancelled`, `error`); `webhooks.state` for Klipper itself (`ready`, `error`, `shutdown`) |
| job.fileName | `print_stats.filename` |
| job.progress | `virtual_sdcard.progress` (file-position based; `display_status.progress` also present) |
| job.elapsed | `print_stats.print_duration` / `total_duration` |
| job.remaining | not reported; estimate from file metadata `estimated_time` and progress |
| job.currentLayer / totalLayers | `print_stats.info.current_layer` / `total_layer` (set by the slicer's `SET_PRINT_STATS_INFO`) |
| job.thumbnail | `server/files/metadata?filename=…` → `thumbnails[].relative_path` (48, 96, 300 px PNG), fetch from `server/files/gcodes/<relative_path>` |
| temps | `extruder`, `extruder1..3` (`temperature`, `target`), `heater_bed`, `temperature_sensor cavity` (chamber) |
| active tool | `toolhead.extruder` (e.g. `extruder1`) |
| per-tool state | `extruderN.state` (`PARKED`, …), `extruderN.extruder_index` |
| filament per tool | `print_task_config`: `filament_exist[i]`, `filament_type[i]`, `filament_sub_type[i]`, `filament_vendor[i]`, `filament_color_rgba[i]` (`RRGGBBAA`), multi-colour in `filament_color_multi`. Index = tool number. Same source `print3d` already uses. |
| filament loaded / runout | `filament_feed left|right` per channel (`filament_detected`, `channel_state` e.g. `load_finish`), `filament_motion_sensor eN_filament.filament_detected` |
| RFID spool info | `filament_detect.info[i]` (vendor, type, colour, temps; `NONE` when no tag) |
| light | `led cavity_led.color_data` (all zero = off) |
| fans | `fan`, `fan_generic cavity_fan / exhaust_fan / circulation_fan` |
| history | `server/history/list` works (status, durations, filament used, file metadata) |

U1-specific objects (`print_task_config`, `filament_feed`, `filament_detect`,
`machine_state_manager`, `defect_detection`, `purifier`) only show up on the U1,
so the driver switches the extras on when `printer/objects/list` contains them.

## Live updates

`printer.objects.subscribe` over the WebSocket works: the first response
holds full state, then `notify_status_update` sends **only changed fields**
(e.g. `{"temperature_sensor cavity":{"temperature":27}}`), about once a
second while idle. `notify_proc_stat_update` (host CPU and network stats)
also arrives once a second; ignore it. The driver must merge deltas into its
last full state.

## Cameras

`server/webcams/list` returns two entries:

1. **`case`**: the chamber camera, `service: webrtc-camerastreamer`,
   `stream_url: /webcam/webrtc`, `snapshot_url: /webcam/snapshot.jpg`,
   16:9, `target_fps 15`. It is served by **camera-streamer**, whose index
   page (`/webcam/`) lists more endpoints than Moonraker reports:

   | Endpoint | Measured |
   |---|---|
   | `/webcam/snapshot.jpg` | 1920×1080 JPEG, ~190 KB, 0.18 s |
   | `/webcam/stream.mjpg` | MJPEG, ~12 fps at 1080p, **~2.3 MB/s (~18 Mbit/s)** |
   | `/webcam/stream.mjpg?fps=5` | ~4.4 fps, ~0.84 MB/s |
   | `/webcam/stream.mjpg?fps=1` | ~1 fps, ~150 KB/s |
   | `/webcam/stream.h264` | raw H.264, ~270 KB/s (~2.2 Mbit/s) |
   | `/webcam/webrtc` | WebRTC, own signalling (below) |

2. **`gui`**: a mirror of the printer's **touchscreen**, `service: iframe`,
   `/screen/`, snapshot `/screen/snapshot` (PNG 480×320). Not a camera, but
   a nice extra: show the printer's own screen in the app.

Timelapses are in the `camera` file root (`server/files/list?root=camera`):
`.mp4` plus a `_cover.jpg` per print, so timelapse viewing (v1.1) is easy.

### WebRTC signalling (camera-streamer)
Not WHEP. The browser player POSTs JSON to the same URL:
1. `{"type":"request","iceServers":[…]}` → server returns an SDP offer with
   an `id` and its `iceServers`.
2. `{"type":"answer","id":…,"sdp":…}` with the client's answer.
3. `{"type":"remote_candidate","id":…,"candidates":[…]}` for ICE.

The page uses Google's public STUN server; on the LAN or Tailscale an empty
ICE server list should work and avoids an outside request. **Verified in M2**:
an empty list connects on the LAN; the stream is H.264 at ~2.1–2.2 Mbit/s
(MJPEG: ~18 Mbit/s). The server opens a `keepalive` data channel and
expects `pong` replies. Android needs `ACCESS_NETWORK_STATE`, or
libwebrtc aborts on its network thread.

### Camera recommendation
MJPEG at full rate is ~18 Mbit/s, too heavy for mobile data over Tailscale
and for several tiles at once. Plan:
- **Dashboard tiles:** snapshot polling or `stream.mjpg?fps=1`.
- **Full screen on Wi-Fi:** `stream.mjpg` (simplest, works in M1).
- **Full screen elsewhere:** WebRTC (H.264, ~8× less data). Move the
  `webrtc` camera driver from v1.1 into M2.
- The camera config gets an optional **max fps**, appended as `?fps=` for
  camera-streamer.

## Print run (2026-12-07, santa cap gem, tool 3 then tool 2 at layer 14)

Recorded the whole job over the WebSocket (start to finish, ~11 min) plus
status snapshots while warming up, mid-print and complete. Fixtures:
`websocket_subscribe_print_run.json`, `printer_objects_query_printing*.json`,
`printer_objects_query_complete.json`, `camera_probes_printing.json`.

Timeline (seconds from start):

| t | Event |
|---|---|
| 10 | `print_stats.state` → `printing`, `machine_state_manager.main_state` 1, layer 0/25 |
| 34 | active tool → `extruder2`; `action_code` 136 (preparing/heating) |
| 99 to 200 | `action_code` 0 → 2 → 0 (calibration steps) |
| 302 | layer 1: the real print starts **~5 min after** state became `printing` |
| 496 | layer 14 |
| 504 | active tool → `extruder1` (tool change, ~8 s into layer 14) |
| 564 | layer 25 |
| 579 | `print_stats.state` → `complete`, `main_state` 0 |

What this means for the driver:
- **"Printing" at layer 0 is really "preparing".** Show *Preparing* while
  `current_layer` is 0 or `machine_state_manager.action_code` ≠ 0, and don't
  start the ETA until layer 1. Map the `action_code` values later (136 and 2
  seen here).
- **Update rate:** 2,462 status updates in 11 min. `idle_timeout.printing_time`
  and `print_stats` durations tick ~4×/s. Don't subscribe to `idle_timeout`;
  compute elapsed time locally; throttle UI rebuilds to ~2/s.
- `exclude_object.current_object` toggles per layer (useful later for
  per-object progress, not needed now).
- Camera while printing is the same as idle: 1080p MJPEG ~12 fps,
  ~2.2 MB/s; H.264 ~290 KB/s.
- Job totals from history: 295 s printing, 568 s total (slicer said 4:41).
- `notify_gcode_response` carries console lines, e.g. "Changed main state to
  PRINTING"; ignore in v1.

## Still to do on the U1
- ~~Capture while printing and during a tool change~~: done (above).
  Still missing: **paused**.
- Capture an error state if one happens naturally (don't cause one).
- Light on/off: find the right command (`SET_LED LED=cavity_led …` or a
  macro) during M3; not tested, since it changes printer state.
- Check whether pause/resume/cancel go through the firmware's own
  `PAUSE` / `RESUME` / `CANCEL_PRINT` macros (they exist) when M3 starts.
- Stock firmware: what changes without paxx12. Done 2026-12-14 with
  the capture in [docs/testing/capture-klipper-printer.md](../testing/capture-klipper-printer.md);
  findings in SPEC §4.1.1.
- Port **8883** (MQTT over TLS) is open on the U1, found by the capture
  script's port check. Probably Snapmaker's own app/cloud channel; not
  needed for Moonraker, but note it if stock firmware has no Moonraker
  camera.
- Next prints: run `tools/capture_moonraker.py --label printing` (and
  `paused` if a print gets paused anyway) to fill the missing states.
