# Printvoyant — Product & Technical Spec

Status: **Draft v0.1** (2026-12-07): requirements gathering, nothing built yet.
Owner: Kevin

Printvoyant is a mobile app for watching 3D printers and their print jobs, live
camera video included. It is built with Flutter: **Android first**, iOS later
from the same codebase.

---

## 1. Goals and non-goals

### Goals
- See every printer at a glance: state, job, progress, ETA, temperatures.
- Watch live camera video from each printer, full screen when wanted.
- Get told when something needs attention (finished, failed, paused, error,
  filament runout) while the app is open. With the app closed: later (R9).
- Add, edit and remove printers in the app: name, address, credentials,
  cameras. No rebuild needed for a new printer *of a supported type*.
- Basic job control (pause / resume / cancel, light on/off) behind
  confirmation, which can be switched off per printer for monitor-only use.
  Wanted, but not in the first build (R7).

### Non-goals (for now)
- Slicing, or uploading and starting new prints. (The `print3d` CLI already
  does that; it may come later.)
- Full printer control (jogging axes, editing macros, config files).
  Mainsail, Fluidd, Bambu Handy and Prusa Connect already do this.
  A separate control-panel app from this repo covers it: see
  [PANEL_SPEC.md](PANEL_SPEC.md) (R23).
- Our own cloud service or user accounts.
- Supporting a new printer *type* without an app release (see §3).

---

## 2. Requirements notes (running log)

Notes from conversations, newest last. Each later section points back here.

| # | Date | Note |
|---|------|------|
| R1 | 2026-12-07 | Flutter app; Android first, iOS later. |
| R2 | 2026-12-07 | Main purpose: monitor print jobs and printers, including streaming video from their cameras. |
| R3 | 2026-12-07 | Users add printers in the app, with per-printer specifics: network address, authentication, etc. |
| R4 | 2026-12-07 | Printer *classes* (Klipper/Moonraker, Bambu, Prusa…) are compiled into the app. A new class may need a new release. That is acceptable. |
| R5 | 2026-12-07 | Fleet to support first (owner's printers): **Snapmaker U1** (Klipper/Moonraker), **Bambu Lab A1 mini** (LAN mode), **Original Prusa MK3.9S** (PrusaLink). |
| R6 | 2026-12-07 | Remote access for v1: Tailscale (user's VPN) is fine. No cloud or relay. |
| R7 | 2026-12-07 | Pause, resume and cancel ("quit") are wanted, but not in the first build. |
| R8 | 2026-12-07 | Showing loaded filament and colours, when the printer reports them, is a nice enhancement (not required for the first build). |
| R9 | 2026-12-07 | Skip monitoring and notifications with the app closed for now. |
| R10 | 2026-12-07 | Video needs a play/pause control to turn streaming on and off. |
| R11 | 2026-12-07 | Bambu: requiring Developer Mode on the printer is acceptable. |
| R12 | 2026-12-07 | No camera for the Prusa for now. Possibly later: a Wyze cam running **Thingino** firmware. |
| R13 | 2026-12-07 | The project is **open source**. |
| R14 | 2026-12-07 | It should work for other people's printers, not only the owner's fleet. |
| R15 | 2026-12-07 | License: **GPL-3.0** (`LICENSE` in repo root). |
| R16 | 2026-12-07 | Release on Google Play, with a checklist in the spec. Planned order: GitHub Releases first, then the Play closed test around M4, then Play production; F-Droid alongside. |
| R17 | 2026-12-07 | Owner's U1 runs community **paxx12** firmware, not stock. Support both with one driver that detects features; mark paxx12-only findings (§4.1.1). |
| R18 | 2026-12-07 | Owner confirmed **Developer Mode is on** on the A1 mini (firmware 01.08.01.00). |
| R19 | 2026-12-11 | Browse the files stored on each printer and start (play) one, where the printer allows it. Part of M3, U1 first (§6.3). Upload, delete and rename are not included. |
| R20 | 2026-12-11 | Delete files on the printer: select several, then delete after a confirmation (§6.3.1). Save a camera picture to the device's photo gallery with a camera button on the printer screen (not dashboard tiles), with a flash (§5). Both on Android and iOS. |
| R21 | 2026-12-12 | A macOS version of the app (same features as iOS; §6.3 FTPS and §9 secrets notes cover the differences). |
| R22 | 2026-12-18 | An **Android TV** app: a watch-only wall of printers and cameras, a separate listing (`tv` flavor), with printers sent from the phone or Mac app instead of typed with a remote (§6.5). |
| R23 | 2026-12-19 | A separate **control panel** app for Android phones and tablets that copies most of a printer's front panel over the LAN. Mounted at the printer, laid out like the **Snapmaker U1** screen at first. Same repo, shared drivers, own flavor and spec: [PANEL_SPEC.md](PANEL_SPEC.md). Printvoyant itself stays monitoring first. |

---

## 3. Core concept: drivers vs. printer instances

This is the key architectural decision, and it follows R3 and R4.

```
 compiled into the app                    configured by the user at runtime
 ─────────────────────                    ─────────────────────────────────
 PrinterDriver (a "class")    1 ──── *    PrinterInstance
   id: "moonraker"                          id, name, driverId
   displayName, icon                        connection: host, port, TLS…
   configSchema  ───── drives ────────►     credentials (secure storage)
   capabilities                             cameras: [CameraSource…]
   connect(instance) → PrinterSession       options (read-only, notify…)

 CameraDriver (a "class")     1 ──── *    CameraSource
   id: "mjpeg" | "rtsp" | "webrtc"         driverId, url / params
       | "bambu-jpeg" | "snapshot"          credentials, rotation, flip
```

### 3.1 PrinterDriver (built in)
Each driver declares:
- **configSchema**: the fields the "Add printer" form shows (host, port, API
  key, serial number, access code…) with types, defaults, validation and
  which ones are secret. The form is generated from it, so a new driver gets
  its setup screen for free.
- **capabilities**: what the type can do, which the UI reads to show or hide
  things: `pause`, `resume`, `cancel`, `light`, `multiTool`, `amsSlots`,
  `thumbnails`, `history`, `layerInfo`, `chamberTemp`, `builtInCamera`.
- **connect()**: returns a `PrinterSession`, which emits a stream of
  normalised `PrinterStatus` and runs commands.
- **discover()** (optional): find printers on the LAN.
- **builtInCameras(instance)** (optional): cameras the printer itself
  reports, so the user does not type URLs by hand.

### 3.2 Camera sources are separate from printers
A camera is its own pluggable thing, not part of the printer driver, because:
- One printer can have several cameras (built-in plus a webcam on a stand).
- A generic camera type (MJPEG URL, RTSP URL) lets the user add *any*
  network camera **without a release**, even to a printer type whose own
  camera we do not support yet.
- Some cameras are proprietary (Bambu's) and need their own camera driver.

So: printer types need a release, but most cameras don't.

### 3.3 Normalised status model
All drivers map to one model so the UI never special-cases a brand:

```
PrinterStatus
  connection: connecting | online | offline | authError | error(msg)
  state: idle | printing | paused | finishing | finished | cancelled
         | error | busy | unknown
  job?: { fileName, thumbnail?, progress 0..1, elapsed, remaining?, eta?,
          currentLayer?, totalLayers?, startedAt }
  temps: [ { id: nozzle0|nozzle1|bed|chamber…, actual, target? } ]
  tools?: [ { index, active, filament: { type, colorHex, name? } } ]
  fans?, speedFactor?, lightOn?
  message?: printer's own status / error text
  raw: driver-specific map (for a "details" page and debugging)
```

---

## 4. Printer drivers for v1

Facts below are from prior knowledge of these APIs. Those marked **(verify)**
must be confirmed by a spike against the real printer before coding on them.

### 4.1 Klipper / Moonraker (Snapmaker U1, and any Klipper printer)
- **Transport**: Moonraker HTTP API plus JSON-RPC over WebSocket
  (`ws://host:7125/websocket`). Subscribe with `printer.objects.subscribe`
  to `print_stats`, `virtual_sdcard`, `display_status`, `extruder*`,
  `heater_bed`, `toolhead`, `fan`, `webhooks`; updates are pushed.
- **Auth**: none (trusted network), API key (`X-Api-Key`), or user login
  (JWT via `access.login`). Support all three.
- **Job info**: file metadata and thumbnails from `server/files/metadata`;
  history from `server/history/list`.
- **Controls**: `printer.print.pause / resume / cancel`; lights via a
  user-chosen G-code macro or Moonraker power device (config field).
- **Cameras**: `server/webcams/list` returns configured webcams with
  `stream_url`, `snapshot_url`, `service` (mjpegstreamer, webrtc-camerastreamer,
  hls…), rotation and flip. Pre-fill CameraSources from this. The URLs are
  relative and served by the web server (port 80), not Moonraker's port, so
  the driver has a separate "web port" setting (default 80).
  An IP camera in this list (`rtsp://…`) comes without its login, often by
  a `.local` name phones can't resolve. Edit printer lists the cameras the
  printer reports with a switch each (`settings.hiddenCameras`); the user
  turns one off and adds it again with its login. A user camera at the same
  stream (scheme, port, path, and host, with `.local` names resolved where
  possible) replaces the printer's entry on its own.
- **Multi-tool**: the U1 has 4 toolheads; show per-tool temps and filament.
  **Verified on the U1 (M0, paxx12 firmware):** temps in `extruder`,
  `extruder1..3`; active tool in `toolhead.extruder`; filament type and
  colour per tool in `print_task_config`; chamber temp in
  `temperature_sensor cavity`; layers in `print_stats.info`. Details:
  [spike notes](spikes/m0-u1-moonraker.md). Same on stock firmware (§4.1.1).
- **U1 camera verified (paxx12):** camera-streamer exposes snapshot, MJPEG (with
  `?fps=`), raw H.264 and WebRTC; plus a mirror of the touchscreen. See the
  spike notes for measured bandwidth.
- Discovery: zeroconf is loaded but `_moonraker._tcp` was not seen on the
  U1. Manual entry for v1.

#### 4.1.1 U1 firmware variants: stock vs. paxx12 (R17)
M0 results came from community **paxx12** firmware
(`software_version` `2.0.0-paxx12-24`). Stock firmware
`2.1.2.159_20261110113009` was captured on 2026-12-14
(fixtures: `test/fixtures/moonraker/snapmaker_u1_stock/`).

| Feature | Source | On stock (2.1.2)? |
|---|---|---|
| Moonraker API + WebSocket | Snapmaker (`snapmakercloud` component present) | Yes |
| `print_task_config`, `filament_feed`, `filament_detect`, `machine_state_manager` | Snapmaker Klipper code | Yes |
| Chamber temp (`temperature_sensor cavity`), `led cavity_led` | Snapmaker config | Yes |
| camera-streamer on port 80 (snapshot, MJPEG, H.264, WebRTC) | paxx12 | **No.** nginx still proxies `/webcam/` but answers 502; no camera server runs |
| Chamber still `camera/monitor.jpg` (1920×1080, rewritten about every 2 s, also while idle) | Stock (used for defect detection) | Yes, through Moonraker: `/server/files/camera/monitor.jpg`. The `camera` root also holds timelapse `.mp4`s |
| "gui" webcam (touchscreen mirror at `/screen/`) | paxx12 | No (`/screen/` serves Fluidd) |
| Moonraker trusted with no login (`trusted: true`) | Configuration | Yes |
| Webcams added in Mainsail/Fluidd | Moonraker database | Kept across firmware changes (an RTSP IP camera was still listed) |

The driver therefore shows the stock U1's chamber camera as a snapshot
camera from `monitor.jpg` when the webcam list gives no camera of the
printer's own and the file exists. A tester's U1 showed no camera after a
finished print with a one-minute freshness rule, so the file may stop
being refreshed when idle: the view instead labels each still with its age
(`Date` minus `Last-Modified`, both by the printer's clock).

**Waking it (verified on Kevin's U1, stock 2.1.2, 2026-12-19):** the
camera sleeps; `monitor.jpg` stops changing about 6 minutes (377 s
measured) after the last wake. Snapmaker's agent wakes it with the
WebSocket-only JSON-RPC method `camera.start_monitor`, params `{"domain":
"lan", "interval": 0, "req_id": <n>}` (over HTTP Moonraker answers "Method
not found for transport HTTP"); it replies `{"state": "success", "url":
"/files/camera/monitor.jpg"}`. Awake, the file changes about 4.7 times a
second (1080p, about 100–160 KB), with no half-written reads in 106
fetches. Printer Tools (FixoLab) does the same, fetching about one frame a
second, plus a connection to the printer's MQTT broker on port 1884 that
the video doesn't need. The app sends the wake call when a view of this
camera starts and every 60 s while it runs; live view polls every 200 ms
and keeps the last frame if a read lacks the JPEG end marker. Measured
from the phone after the camera slept: awake within seconds, 45 distinct
frames in 10 s.
Webcam entries with `service: rtsp` become RTSP cameras.

Rules for the driver:
- **Detect features, never match firmware names.** Use whatever the
  printer reports (webcam list, presence of `print_task_config`, auth
  info from `access/info`). Stock and paxx12 then share one `moonraker`
  driver.
- **No camera found is normal**, not an error: the card says so and offers
  "Add a camera" (generic MJPEG/RTSP/snapshot).
- Webcam entries whose `service` is `iframe` (like the screen mirror) are
  shown as an optional "screen" view, not a camera, or skipped in v1.
- Fixture folders are named `<maker>_<model>_<firmware>`
  (`snapmaker_u1_paxx12/`, `snapmaker_u1_stock/`). Owners of other Klipper
  printers can add one with the read-only capture script,
  [`tools/capture_moonraker.py`](../tools/capture_moonraker.py).
  Tester guide for any Klipper printer, with a ready-made prompt for
  testers who use Claude:
  [docs/testing/capture-klipper-printer.md](testing/capture-klipper-printer.md)
  (good first contribution, §10a).

#### 4.1.2 Creality K2 series (tester capture, K2 Pro, 2026-12-15)
- Creality's own Klipper (`09faed31-dirty`) and an old Moonraker (API
  1.0.5). Fluidd on port 4408, no login. Chamber: `temperature_sensor
  chamber_temp`, `heater_generic chamber_heater`. CFS filament is probably
  in `box` (not read yet). Probe object `prtouch_v3`.
- **Camera: WebRTC only**, on port 8000; Moonraker lists no webcam (its old
  version drops the "enabled" flag, so Fluidd shows none either). Signalling
  as go2rtc's `#format=creality` (v1.9.10): `POST
  http://<printer>:8000/call/webrtc_local`, body base64(JSON
  `{"type":"offer","sdp":…}`) with every ICE candidate in the offer, reply
  base64(JSON) with the answer in `sdp`. Sources: go2rtc, a guide
  (navisualguide.com), and CrealityPrint's own client as documented in
  github.com/jscottdouglas/creality-cfs-bridge `docs/CAMERA.md`. The camera
  (libpeer, `cname:pear`) needs a **sendrecv** transceiver (recvonly: no
  frames) and an offer with **one H264 codec**: it copies that payload type
  into its answer next to a fixed 96 H264 and reads garbage otherwise. Only
  the POSTed copy is cut down. The answer has no `a=msid`.
- Build 8 sent a full libwebrtc offer, recvonly: iOS refused the answer
  (`setRemoteDescription` failed). Build 9 (one-codec offer, sendrecv) was
  refused too. Feeding the documented K2 answer to libwebrtc in the iOS
  Simulator and on macOS: accepted with the app's unified-plan offer
  (video only), refused when an audio m-line sneaks in ("order of m-lines").
  iOS offers H264 High at 96 and baseline at 98; build 10 sends baseline
  (not 96, which the camera adds itself), and tapping a camera error shows
  the full text with the offer and the camera's answer, to copy.
  Build 10 on the tester's iPhone: still refused, "order of m-lines". The
  copied detail showed why: on a real iPhone the offer also has a
  **recvonly audio section** (mid 1), which the app never asked for, and
  the camera answers the video section only. The app now adds every
  section the camera left out back into its answer, rejected (port 0,
  inactive), in the offer's order. The tester's real answer, run through
  libwebrtc on macOS against a video + audio offer, was refused as sent
  (the same error) and accepted after this fix.
  **Not yet seen working in the app (verify).**
- Some K2s list the camera in Moonraker as `webrtc-camerastreamer` with
  `stream_url` `http://<ip>:8000/call/webrtc_local`; the mapper turns that
  into the Creality camera too.
- The driver offers this camera when the webcam list gives none, the
  printer has a `prtouch*` object and port 8000 answers. No snapshot, so
  dashboard tiles play WebRTC too. Pictures are near black with the chamber
  light off.

### 4.2 Bambu Lab, LAN mode (A1 mini; later P1/X1/H2D)
- **Transport**: MQTT over TLS, port 8883, user `bblp`, password = LAN access
  code. Subscribe `device/<serial>/report`; publish `{"pushing":{"command":"pushall"}}`
  to `device/<serial>/request` for a full state dump, then deltas arrive
  (about every 2 s on the A1 mini). **Verified in M0**, see
  [Bambu spike notes](spikes/m0-bambu-a1-mini.md).
- **TLS**: self-signed / Bambu CA certificates. Pin the printer's certificate
  on first connect (trust on first use) or bundle Bambu's CA. No blind
  "accept all".
- **Status**: `gcode_state`, `mc_percent`, `mc_remaining_time`, `layer_num`,
  `total_layer_num`, `nozzle_temper`, `bed_temper`, AMS / AMS lite trays,
  `print_error`, HMS error codes (map codes to text; a table ships in app).
- **Developer Mode is required** (R11). Recent Bambu firmware
  ("authorization control") limits third-party access in LAN mode unless
  Developer Mode is on, so the app simply requires it. The add-printer screen
  says so, and Test connection reports clearly when it looks off (e.g.
  status arrives but commands are rejected).
- **Controls**: pause / resume / stop and light via `print` / `system`
  commands.
- **Camera**:
  - A1 / A1 mini / P1: proprietary JPEG stream over TLS on port **6000**
    (auth packet with `bblp` + access code, then length-prefixed JPEG
    frames). Needs its own `bambu-jpeg` camera driver. **Verified on the
    A1 mini:** 1680×1080, ~0.46 fps (a frame every ~2 s) while idle,
    ~83 KB/s; no extra setting was needed. Show the age of the last frame
    so a slow stream doesn't look frozen. **(verify)** fps while printing.
  - X1 / P1S-with-upgrade / H2D: RTSPS on port 322
    (`rtsps://bblp:<code>@host:322/streaming/live/1`).
- **Thumbnail**: not in MQTT; fetch the job's `.3mf` over FTPS (port 990)
  and extract the plate image. Nice-to-have, v1.1.
- **Discovery**: **verified**, SSDP `NOTIFY` on UDP 2021 carries serial,
  model code, user's printer name, firmware and LAN/cloud mode, so the user
  only types the access code. The serial is also the TLS certificate's CN.
- **Chamber temp**: A1/A1 mini report a dummy `chamber_temper` (5); hide it
  on models without a chamber sensor.

### 4.3 Prusa / PrusaLink (MK3.9S; also MK4, Core One, XL, MINI)
- **Transport**: HTTP REST, polled (no push): `/api/v1/status`, `/api/v1/job`,
  `/api/v1/info`. Poll every 2 to 5 s while visible, slower in background.
  **Verified on the MK3.9S** (idle): 20 to 90 ms per request by IP; `/api/v1/job`
  returns 204 when idle. See [Prusa spike notes](spikes/m0-prusa-mk3-9s.md).
- **Auth**: `X-Api-Key` header, or HTTP Digest (user `maker` + password)
  depending on firmware. Support both. The MK3.9S offers Digest in its 401
  and also accepts the API key.
- **Controls**: `PUT /api/v1/job/<id>/pause|resume`, `DELETE /api/v1/job/<id>`.
- **Thumbnail**: **verified**, file `refs.thumbnail` gives a PNG; `refs.icon`
  is often 404, so use `thumbnail`.
- **Filament**: type only (`telemetry.material` on the legacy
  `/api/printer`), no colour.
- **Camera**: PrusaLink does not stream video and the MK3.9S has no
  built-in camera. **None for now (R12)**; the Prusa card shows status only.
  Planned later: a Wyze cam flashed with **Thingino** firmware, which serves
  standard RTSP and HTTP snapshots/MJPEG, so the generic `rtsp`, `mjpeg` and
  `snapshot` camera drivers cover it with no Prusa-specific code. Same for
  other users' IP cameras.
- **Discovery**: the `.local` host name resolves, but no PrusaLink service
  is advertised; manual entry. Lookups by `.local` name took ~5 s each on
  macOS (vs ~30 ms by IP), so drivers resolve a name once and reuse the IP
  (applies to all printer types).

### 4.4 Generic, not U1-specific (R14)
Because the app is for other people's printers too, each driver targets the
protocol, not the owner's model:
- `moonraker` works for any Klipper printer (Voron, Creality K1 with
  Moonraker, Sovol, RatRig…). U1 multi-tool and filament support is an
  optional layer that switches on when the printer reports those objects.
- `bambu` covers all LAN-mode models; the camera driver is picked by model
  (port-6000 JPEG vs RTSPS).
- `prusalink` covers MK4/MK3.9/Core One/XL/MINI.
- Unknown values (an unrecognised state, a missing temp) must degrade
  gracefully, never crash or hide the printer.

### 4.5 Later candidates (each a release)
OctoPrint (high priority for other users: very common), Prusa Connect
(cloud), Bambu Cloud, Elegoo/Creality (SDCP), Obico. Not in v1.

---

## 5. Camera drivers for v1

| Driver | Used by | How in Flutter |
|---|---|---|
| `mjpeg` | Klipper webcams (crowsnest/ustreamer), many IP cams | Own widget: HTTP multipart parser → `Image.memory` frames. Lowest latency, no native code. |
| `snapshot` | Any camera with a still URL; also the low-bandwidth mode | Poll the URL every N s. |
| `rtsp` / `rtsps` | Bambu X1/H2D, IP cams, Buddy3D (?) | `media_kit` (libmpv/ffmpeg). libmpv doesn't verify TLS (its `tls_verify` option can't even be set), so for Bambu the app checks the port-322 certificate against the MQTT pin before playing (same certificate on 322 and 8883). |
| `webrtc` | Klipper `camera-streamer` (U1), go2rtc | `flutter_webrtc` with camera-streamer's own JSON signalling (not WHEP); WHEP for go2rtc later. **Moved into M2**: the U1's full-rate MJPEG is ~18 Mbit/s, too heavy off Wi-Fi. |
| `hls` | Some Klipper setups | `media_kit`. |
| `bambu-jpeg` | Bambu A1/P1 | Own: `SecureSocket` to :6000, auth packet, frame reader → same widget as MJPEG. |

Camera UI requirements:
- **Play / pause button on every video view** (tile and full screen) that
  starts and stops the stream (R10). Paused = the connection is closed, not
  just hidden, and the last frame stays on screen, dimmed, with a play icon.
  A setting picks the default per camera: start playing, or start paused
  (useful on mobile data).
- Tile in dashboard (small, low frame rate or snapshot to save battery/data).
- Optional **max fps** per camera (passed as `?fps=` to camera-streamer;
  frames dropped client-side otherwise).
- Full-screen view: pinch-zoom, rotate/flip per camera, landscape.
- Only stream cameras that are on screen; stop when backgrounded.
- **Save a picture to the gallery (R20, done 2026-12-11)**: a camera button
  on the printer screen's camera and in full screen, not on dashboard
  tiles. It saves the picture on screen at the camera's resolution
  (MJPEG and port-6000 frames as sent; RTSP via mpv's screenshot; WebRTC
  via `captureFrame`, PNG), turned by the camera's flip and rotation, as
  JPEG named like "X-wing 2026-12-11 19-42-05". The camera area flashes
  white, a haptic tap, then "Saved to Photos". Uses `gal`. **iOS** asks
  only to add photos (`NSPhotoLibraryAddUsageDescription`): saving into
  an album would need full library access, so there is no album.
  **Android** saves to a "Printvoyant" album (no prompt from Android 10;
  `WRITE_EXTERNAL_STORAGE` up to API 29). Checked on the iPad simulator
  with the X1C's RTSPS camera (1168×720). Not yet tried on Android.
- Sharing a picture: later.
- Show stream status (connecting, live, fps, error and reason).

---

## 6. Features and screens

### 6.1 v1 (Android MVP)
1. **Dashboard**: grid/list of printers. Each card: name, state chip,
   camera snapshot or live tile, job name, progress bar, time left / ETA,
   nozzle & bed temp. Offline printers greyed with "last seen".
2. **Printer detail**: big live video, job panel (thumbnail, file, layer
   x/y, elapsed, remaining, ETA clock time), temps with targets, printer
   message/errors. Then, after the first build:
   - controls (pause/resume/cancel/light) with confirm dialog (R7);
   - loaded filament per tool / AMS slot with type and colour swatch, only
     where the printer reports it (U1 toolheads, Bambu AMS lite) (R8).
3. **Add / edit printer**: pick type → form generated from the driver's
   configSchema → **Test connection** (reports reachable / auth OK /
   camera OK separately) → save. Optional LAN discovery to pre-fill.
4. **Cameras**: per printer, list of CameraSources: auto-detected ones plus
   user-added (pick type, URL, credentials, rotation).
5. **In-app alerts** (app open only, R9): per printer on/off for: finished,
   failed/cancelled, paused (runout, user, error), error, printer went
   offline mid-print.
6. **Settings**: theme (light/dark/system), units (°C/°F), data-saver (snapshots on mobile data), export/import
   config (without secrets, or encrypted).

### 6.2 v1.1+
- Android home-screen widget (progress of active prints).
- Android "Live Update" / ongoing progress notification during a print.
- Print history and stats per printer.
- Bambu thumbnails via FTPS; WebRTC cameras.
- Timelapse viewing/download (Moonraker timelapse, Bambu SD card).
- iOS build (Live Activities for progress).
- Tablet / landscape multi-camera wall.

### 6.3 Printer files and starting prints (R19)
Browse the print files already on a printer and start one. Probed on all
four printers (2026-12-11):

| | Listing | Details, thumbnail | Start |
|---|---|---|---|
| Moonraker (U1) | `server/files/directory?path=gcodes&extended=true`: files with full metadata in one call, plus folders (hide dot-folders such as `.thumbs`) | In the listing: `estimated_time`, `filament_weight` per tool, `filament_colour` / `filament_type` (`;`-separated), `thumbnails` (up to 300×300) | `printer.print.start {filename}` |
| PrusaLink (MK3.9S) | `GET /api/v1/storage`, then `/api/v1/files/<storage>/`: `children` with 8.3 `name` and full `display_name`; no size on the MK3.9S | `refs.thumbnail` / `refs.icon` (with the API key); `GET` on the file for its metadata | `POST /api/v1/files/<storage>/<name>`; 409 when busy |
| Bambu (A1 mini, X1C) | FTPS, implicit TLS on port 990, user `bblp` + access code; `.gcode.3mf` at the root and in `cache/` (jobs sent from a slicer); names contain spaces | Inside the `.3mf`: `Metadata/plate_N.png` and `Metadata/slice_info.config` (time, grams, filaments per plate). Read only the zip's end and the parts needed, not the whole file | MQTT `print.project_file` with `url: file:///sdcard/<path>`, `param: Metadata/plate_N.gcode`, `use_ams`, `ams_mapping` (as printer-tools does) |

- **Driver interface**: capabilities `files` and `startPrint`;
  `listFiles(folder)`, `fileDetails(file)`, `startPrint(file, options)`.
- **Screens**: a Files button on the printer screen → list (newest first,
  search, folders, thumbnails) → file screen with a big thumbnail,
  estimate, filament per tool next to what is loaded, and **Print**.
- **Safety**: Print shows only with Job controls on and the printer online
  and idle / finished / cancelled. The confirm dialog needs "The plate is
  clear" ticked, and warns when the file's filament type or colour doesn't
  match what is loaded (U1 toolheads, Bambu AMS slots, Prusa material).
- **Order**: Moonraker, then PrusaLink, then Bambu after a spike.
- **Done 2026-12-11**: Moonraker (U1) and PrusaLink (MK3.9S) listing and
  file screens, checked on the phone. The MK3.9S listing and file details
  carry no time or filament, so they are read from PrusaSlicer's default
  name (`…_0.2mm_PLA_MK3.9S_17m.bgcode`) when it has that form. The
  listing takes ~1 s for 100 files. Starting a print from the app not yet
  tried on the Prusa.
- **Bambu FTPS spike (2026-12-11)**:
  - Port 990 has the same certificate as MQTT on both printers, so the
    learned pin covers files.
  - **A1 mini** (server "BBL-P003"): works from Dart (`BambuFtps`). LIST
    is Unix `ls -l` style (names with spaces), no MLSD, no REST. Stopping
    a RETR early drops the control connection, so each partial read is
    its own login (~1 s). Reading the first 48 KB of a `.3mf` takes 1 to
    2 s. One fixed passive port (2024): one transfer at a time.
  - **X1C** (vsFTPd 3.0.3): REST works, but the data connection must
    resume the control connection's TLS session ("522 SSL connection
    failed: session reuse required"). Its TLS has no extended master
    secret, so resuming is "legacy resumption", which Dart's TLS, JDK 17
    and Android's Conscrypt won't do (tried 2026-12-11). **Solved with
    BouncyCastle** (`bctls-jdk18on` 1.87, MIT-style licence): its low-level
    client resumes the control session given in `getSessionToResume()`
    with `allowLegacyResumption()` on. Android only, through a method
    channel (`NativeFtps.kt`, used when the 220 greeting says vsFTPd); the
    APK grew 0.4 MB after R8. Checked on the phone: 75 files with images,
    time, grams and AMS slot colours, each file's front read in 0.4 to
    1.5 s. The X1C also has 0-byte `.gcode.3mf` files (failed uploads?),
    which are hidden. Starting from the app works on the X1C too
    (blackwing-topper, AMS slot 1, 2026-12-11).
  - **X1C on iOS (2026-12-11)**: Apple's TLS can't be told to resume a
    given session on another port, so `ios/Runner/FtpsSession.swift` uses
    OpenSSL (`OpenSSL-Universal` pod, 3.6): `SSL_set_session` with the
    control session, TLS 1.2, pin checked as on Android. Same
    `printvoyant/ftps` channel. Checked from the Mac against the X1C with
    `tool/ios_ftps_probe/run.sh x-wing <pin>`: data sessions resumed,
    LIST of 114 entries in 0.35 s, 64 KB front of a `.3mf` in 0.4 s,
    wrong pin and wrong code refused.
  - **macOS (R21, 2026-12-12)**: the macOS target compiles the same two
    Swift files from `ios/Runner/` (`NativeFtps.swift` imports
    `FlutterMacOS` there) with the same pod, registered in
    `macos/Runner/MainFlutterWindow.swift`.
  - **Inside a `.3mf`** (Bambu Studio / Orca order): plate images first,
    then `Metadata/plate_N.json` (`filament_colors`, `filament_ids` used),
    `project_settings.config` (filament types), then the G-code, whose
    header has the time and weight; `slice_info.config` (per-plate time,
    weight, filaments) comes after the G-code. So the first ~40 to 60 KB
    give thumbnail, colours, types, time and weight without REST.
- **Answered 2026-12-11**: `project_file` for a file already on the SD
  card works without `md5` (A1 mini started `ornament_striped` from the
  app). A1 mini file list, details and start: done.
- **(verify) Bambu**: plate
  choice for multi-plate projects; AMS mapping pre-filled from matching
  slots, editable; bed levelling and timelapse switches.

#### 6.3.1 Deleting files (R20, done 2026-12-11)
- **Driver**: capability `deleteFiles`; `deleteFile(file)`, files only.
  - Moonraker: `server.files.delete_file {path: "gcodes/<path>"}`.
  - PrusaLink: `DELETE /api/v1/files/<storage>/<path>` → 204. 409 "File
    is busy" when it is being printed, and also while the printer's
    screen shows the file (it opens a just-uploaded file); the app says
    to close it there.
  - Bambu: FTP `DELE` on the control connection. No data connection, so
    plain Dart works on the X1C too.
- **Screens**: long-press a file to start selecting; taps then toggle.
  The bar shows "N selected", Select all and Delete; back or ✕ ends
  selecting. The confirmation lists the files (first six) and says it
  can't be undone; Cancel is the default, Delete is red. Files go one
  at a time with "Deleting X of N…", a summary of any failures, then
  the list reloads. The file screen has a Delete button too.
- **Safety**: needs Job controls on, like Print. Folders can't be
  selected. The current job's file (matched by name without
  `.gcode`/`.3mf`/`.bgcode`) can't be selected and is checked again
  just before deleting.
- **Checked**: throwaway files deleted through the drivers on the U1,
  MK3.9S, A1 mini and X1C; selecting refused with Job controls off on
  the iPad simulator. The whole flow in the app not yet tried.

### 6.5 Android TV (R22)

A separate Android app for TVs, built from the same code:
`flutter run --flavor tv` / `flutter build apk --flavor tv` (app ID
`io.github.osbock.printvoyant.tv`, Leanback launcher entry, banner, no
touchscreen needed, min SDK 28). Dart picks the TV UI from `appFlavor`
(lib/main.dart, lib/features/tv/). Since Android has flavors, phone builds
name theirs too: `--flavor phone`.

- **Watch only**: a wall of printer tiles (camera picture every 2 s, name,
  state, job progress, temperatures), up to 9 on one screen, more scroll.
  Select opens one printer: live camera large, status beside it, its other
  cameras to pick. No job controls, files, or add/edit form. A printer can
  be removed from the TV. The screen stays on while the app is open.
- **Remote**: everything is reachable with the D-pad; select/centre and
  gamepad A press; Back goes back. Focus shows as a bright ring. Content
  keeps clear of the screen edges (overscan).
- **Getting printers onto the TV** (lib/core/tv_pairing.dart): Add printers
  on the TV shows its address (port 47630), a 10-letter code and a QR code
  (`printvoyant://tv/pair?h=…&c=…`). On the phone or Mac, Send to TV (the TV
  button on the overview) takes the address and code; scanning the QR with
  the phone's camera opens that screen filled in (Android intent filter in
  the `phone` flavor, iOS URL scheme). The person picks which printers to
  send.
  - The TV makes a new X25519 key each time the screen opens; the code is
    ~49 bits of SHA-256 of its public key. The phone checks the key against
    the code before sending, so only that TV can read what it sends: the
    printers' settings **and secrets**, sealed with AES-256-GCM under an
    HKDF key from the X25519 shared secret. A passive listener on the LAN
    gets nothing; posing as the TV needs a key matching the code.
  - The code does not authenticate the phone, so the TV lists what came in
    (names and addresses, "replaces" for a printer it already has) and adds
    it only when someone at the TV accepts. The server runs only while
    that screen is open and takes one request at a time.
  - A QR code shown by someone else could point the phone at their own
    "TV": the Send screen shows the address, and the help text says to send
    only to your own TV.
- Tested 2026-12-18 on the Google TV emulator (API 34, 1080p): pairing from
  the Mac, the wall and the printer page with the U1 (live WebRTC 1080p, both
  cameras). Not yet on a real TV, or the QR scan from a phone.
- 2026-12-18 on a Sony Bravia (Android 9, **32-bit ARM**): media_kit's
  `screenshot()` reads libmpv's byte array with a 64-bit layout and throws
  RangeError there, so RTSP tiles (the X1C) had no picture though live video
  played. On 32-bit, `rtspScreenshot` has libmpv write the JPEG to a file
  (`screenshot-to-file`) instead. Release builds now log libmpv errors and
  failed stills (logins redacted), and TV tiles show a camera's error.

---

## 7. Background monitoring and notifications — DEFERRED (R9)

Not in v1. In v1 the app only watches printers while it is open, and
sessions close when it goes to the background. Notes kept below for later.

- Printers live on the LAN and do not push to phones. The app must hold a
  connection or poll.
- **Android plan**: while any watched printer is printing, run a
  **foreground service** with an ongoing notification ("2 printers
  printing: 45%, 80%") that keeps the WebSocket/MQTT/polling sessions
  alive. Stop it when nothing is printing.
  - **(verify)** foreground service type: `dataSync` is capped (about 6 h per
    day on Android 15+), too short for long prints. `connectedDevice` (with
    the `CHANGE_NETWORK_STATE` permission) looks like the right fit for
    "talking to a networked device". Check Play policy wording before relying
    on it.
  - When idle: `WorkManager` periodic check (min 15 min) to notice a print
    that started from elsewhere, then start the service.
- **iOS**: none of that is allowed. iOS needs a push source (see §8). Plan
  for this before the iOS phase starts.
- Notification events are derived in the app by comparing consecutive
  `PrinterStatus` values (state transitions), the same for every driver.

---

## 8. Remote access (away from home)

Printers are only reachable on the home LAN. Options:

| Option | Effort | Notes |
|---|---|---|
| **A. User's VPN (Tailscale/WireGuard)**: app uses LAN/Tailnet addresses | None in app | Recommended for v1. Works for all printer types and cameras. Each printer can have a second "remote address". |
| B. Vendor clouds (Bambu Cloud, Prusa Connect) | Medium; new drivers | Gives real push notifications; ties us to vendor APIs. |
| C. Own small relay/companion (e.g. on a Pi at home) | High | Would also solve iOS push and battery use; a separate project. |

**Decided: v1 = A, Tailscale (R6).** Per printer: `localAddress` + optional `remoteAddress`; the app tries
local first, then remote.

---

## 9. Security and privacy
- Secrets (API keys, access codes, passwords) in `flutter_secure_storage`
  (Android Keystore / iOS Keychain / macOS data protection keychain),
  never in the plain database or exports. On macOS that keychain needs the
  `keychain-access-groups` entitlement, so builds are signed with the
  developer team and a provisioned Mac (R21).
- macOS release builds also need `com.apple.security.network.server`:
  without it the sandbox drops the camera's incoming WebRTC (UDP) packets,
  the connection never forms, and the view falls back to MJPEG after the
  12 s timeout. Debug builds have it, so this only shows in release.
- On a desktop, a window that loses focus keeps its cameras streaming;
  they pause when it is hidden or minimized.
- TLS: trust-on-first-use certificate pinning per printer for self-signed
  certs; show a warning if the certificate changes.
- No analytics or third-party network calls by default. Everything stays on
  the device.
- Controls are opt-in per printer and always confirm; "monitor-only" mode
  hides them entirely.
- Android: allow cleartext HTTP only for LAN addresses (network security
  config), as most printers serve plain HTTP.

---

## 10. Technical architecture

- **Flutter** (latest stable), Dart 3, Material 3.
- **State**: Riverpod. One provider per `PrinterSession`; UI watches
  `PrinterStatus` streams.
- **Persistence**: `drift` (SQLite) for printers, cameras, settings, history
  cache. Secrets separate (above).
- **Networking**: `dio`/`http` (REST), `web_socket_channel` (Moonraker),
  `mqtt_client` (Bambu), `dart:io SecureSocket` (Bambu camera),
  `multicast_dns` / raw UDP (discovery).
- **Video**: `media_kit` (RTSP/HLS), `flutter_webrtc` (later), own MJPEG
  and Bambu-JPEG widgets.
- **Background**: native Android foreground service via a plugin
  (`flutter_foreground_task` or own Kotlin) running the Dart sessions in an
  isolate; `flutter_local_notifications`; `workmanager`.
- **Layout** (proposed):
  ```
  lib/
    core/          status model, capability enums, errors
    drivers/
      printer/     moonraker/  bambu/  prusalink/   (one folder per driver)
      camera/      mjpeg/  snapshot/  rtsp/  bambu_jpeg/  webrtc/
      registry.dart   ← the list of built-in drivers
    data/          drift db, repositories, secure storage
    features/      dashboard/  printer_detail/  printer_edit/  cameras/
                   notifications/  settings/
    background/    foreground service, event detection
  test/
    fixtures/      recorded API/MQTT payloads per driver
  ```
- **Adding a printer type** = new folder under `drivers/printer/`, one
  line in `registry.dart`, fixture tests. No UI changes needed beyond
  optional type-specific detail widgets.
- **Testing**: each driver tested against recorded real payloads
  (fixtures captured during the spikes); a fake driver for UI work and
  screenshots without printers.

---

## 10a. Open source and other users (R13, R14)

- **Public repo from the start.** Never commit real addresses, serials,
  access codes or keys. Test fixtures captured from real printers are
  scrubbed (serials, IPs, file names) by a script before committing.
- **License: GPL-3.0** (R15). Forks and redistributed builds must stay
  open. Consequences:
  - Every dependency must be GPL-3.0-compatible (MIT, BSD, Apache-2.0,
    LGPL, MPL-2.0 are fine). Check licences before adding a package.
  - `media_kit` bundles libmpv/ffmpeg builds; confirm their licence
    (LGPL vs GPL builds) fits **(verify)**.
  - Contributions come in under GPL-3.0 (state it in `CONTRIBUTING.md`;
    no CLA planned).
  - Google Play is allowed for GPL apps; F-Droid is a natural fit.
- **Contributing a printer type** is the main way others will help:
  `CONTRIBUTING.md` with a "how to add a driver" guide, a driver template
  folder, and the rule that every driver ships with recorded fixtures and
  tests, so maintainers can review it without owning that printer.
- **Onboarding for strangers**: first-run screen explaining "printers must
  be reachable from the phone (same Wi-Fi or a VPN like Tailscale)"; per-type
  setup help in the add form (where to find the Bambu access code and turn
  on Developer Mode, where to find the PrusaLink API key, Moonraker auth
  modes); LAN discovery moves up in priority since it saves typing.
- **Fake driver / demo mode** so people can try the app and so screenshots
  for the store and README need no printer.
- **Distribution**: GitHub Releases, F-Droid and Google Play (R16); see
  §10b for the order and the Play checklist.
- CI: GitHub Actions running `flutter analyze` and tests on every PR.

## 10b. Releases and Google Play (R16)

Written 2026-12-07 from general knowledge of Play policy; Google changes
these rules often, so re-check each item in the Play Console before acting.

### Order
1. **GitHub Releases** from the first usable build (M2): signed APKs built
   by CI on a version tag.
2. **Play internal testing** (instant, up to 100 testers) once the Play
   account exists.
3. **Play closed test, 14 days, at least 12 testers** starting around M4.
   This is the slowest step, so recruit testers early (3D-printing
   communities, Klipper/Bambu/Prusa forums and Discords).
4. **Play production** after the closed test and Google's production-access
   review.
5. **F-Droid** alongside, any time after the first public release: it builds
   from source, so the build must be reproducible with no proprietary
   dependencies (no Firebase, Play Services or closed-source analytics).

### Play account
- [ ] Developer account: $25 one-time, identity verification (ID, address,
      phone). Personal account assumed; an organization account would skip
      the closed-test requirement but needs a D-U-N-S number.
- [ ] Check the status of Google's **developer verification for sideloaded
      apps** (announced for 2026 onwards). If it applies, GitHub/F-Droid
      APKs also need the verified identity, so register the app's package
      name under it.
- [ ] Pick the application ID now and never change it (e.g.
      `io.github.<owner>.printvoyant`).

### Build and signing
- [ ] Release builds as **Android App Bundle** (`flutter build appbundle`);
      APK too for GitHub/F-Droid.
- [ ] **Play App Signing** enabled; Google holds the app signing key, we keep
      an **upload key**. Upload key and keystore passwords live only in CI
      secrets and a private backup, never in the public repo.
- [ ] GitHub APKs are signed with our own key; keep that key consistent
      forever (users can't update across a key change). **(verify)** whether
      to use the same key as Play or a separate one.
- [ ] `versionCode` increases on every release; `versionName` follows
      semver. Derived from the git tag in CI.
- [ ] Target SDK meets Play's current minimum (about one year behind the
      newest Android).
- [ ] Test early on the newest Android with the newest target SDK:
      **(verify)** the new local-network-access permission, which this app
      depends on completely.
- [ ] Cleartext HTTP allowed only for LAN/Tailscale addresses (§9).

### Store listing
- [ ] Title, short description (80 chars), full description.
- [ ] Icon 512×512, feature graphic 1024×500, phone screenshots (taken in
      demo mode, §10a), tablet screenshots later.
- [ ] **Privacy policy** page (GitHub Pages or a file in the repo): states
      the app collects nothing and talks only to the user's own printers.
- [ ] Brand names used only to describe compatibility ("works with Bambu
      Lab, Prusa and Klipper printers"); no vendor logos, nothing that looks
      official.
- [ ] Link to source code and the GPL-3.0 licence.

### Play Console forms
- [ ] **Data safety**: "no data collected or shared". Keep it true: no
      analytics or crash-reporting SDKs that phone home.
- [ ] Content rating questionnaire (IARC).
- [ ] Target audience (not aimed at children), ads declaration (no ads).
- [ ] **App access**: reviewers have no printer. Explain demo mode and how
      to switch it on.
- [ ] Permissions declarations as needed. Later, when background
      monitoring (§7) lands: foreground service justification plus a short
      video of the feature.

### Every release
- [ ] CI green; tag `vX.Y.Z`; CI builds AAB and APK.
- [ ] Release notes (Play "What's new" plus GitHub release text and F-Droid
      `fastlane/metadata` changelog, kept in the repo).
- [ ] Staged rollout on Play for production releases.

### macOS (R21)
Outside the Mac App Store, as a Developer ID signed, notarized `.dmg`
(set up 2026-12-12). `tool/macos_release.sh` does it all: Flutter release
build, Xcode archive, export with `macos/ExportOptions.plist`
(`developer-id`, automatic signing, so Xcode's cloud-managed Developer ID
certificate: none in the keychain), checks the hardened runtime (on for
Release and Profile in the Runner target, required for notarization),
makes `build/macos/dist/Printvoyant-<version>.dmg`, notarizes it with
`notarytool` and staples the ticket. Notarizing needs a `notarytool`
keychain profile named `printvoyant`, made once per Mac (see the script).
The DMG itself is unsigned (the cloud certificate can't sign one);
notarized and stapled is enough for Gatekeeper.

## 11. Milestones

| M | Scope | Done when |
|---|---|---|
| M0 | **Spikes** on real printers: Moonraker on U1 (status + camera), Bambu A1 mini MQTT (Developer Mode) + port-6000 camera, PrusaLink on MK3.9S. Capture fixtures. | All **(verify)** items answered; fixtures in repo. **Idle captures done for all three (2026-12-07)**; still open: captures while printing/paused, Bambu Developer Mode, stock U1. |
| M1 | App skeleton, data layer, add/edit printer form from schema, Moonraker driver, MJPEG camera with play/pause. | U1 shows live status + video on an Android phone. **Done 2026-12-07** on a Galaxy S21 Ultra (Android 15): dashboard, detail with live MJPEG (~13 fps), toolhead colours, thumbnail. M1 stores printers in a JSON file (drift later). |
| M2 | Bambu driver + bambu-jpeg camera; PrusaLink driver; generic RTSP/snapshot cameras; WebRTC camera (camera-streamer). **First build.** | All three printers on the dashboard, monitor-only. **Monitoring done 2026-12-07**: U1, A1 mini (MQTT/TLS with learned cert pin, AMS slots, port-6000 camera) and MK3.9S (PrusaLink polling, API key or Digest) on the dashboard; user-added MJPEG/snapshot cameras. WebRTC (camera-streamer) live view done: ~2.2 Mbit/s vs ~18 for MJPEG, MJPEG fallback. RTSP/RTSPS (media_kit) done and checked on an X1 Carbon: live ~0.9 Mbit/s, tiles grab one frame every 10 s; user RTSP cameras with login in secure storage. **M2 complete.** |
| M3 | Controls (pause/resume/cancel), loaded filament + colours, in-app alerts. | Can pause and cancel each printer from the phone. **Controls done 2026-12-11**: opt-in per printer ("Job controls"), each with a confirm dialog; checked on the U1 (Klipper queues a pause behind homing) and the A1 mini (cancel's error code 0300400C shown as Cancelled). Not yet checked on the Prusa or the X1C. Also in M3: **printer files and starting prints** (§6.3, R19), U1 first. |
| M4 | Polish: discovery, settings, export/import, error states, icon, demo mode, privacy policy, store listing. Start the 14-day Play closed test (§10b). | Used daily for a week without issues; 12+ testers opted in. |
| M5+ | v1.1 list (§6.2), background monitoring (§7), then iOS. | |

---

## 12. Open questions

1. ~~Remote access~~: answered, Tailscale (R6).
2. ~~Controls~~: answered, yes but after the first build (R7).
3. ~~Background~~: answered, deferred (R9).
4. ~~Prusa camera~~: answered, none for now; maybe Thingino Wyze later (R12).
5. ~~Distribution~~: answered, GitHub Releases + Play + F-Droid (R16, §10b).
6. ~~Other users~~: answered, yes (R14).
7. ~~License~~: answered, GPL-3.0 (R15).
8. **iOS timing**: soon after Android, or much later? (iOS push needs the
   §8 option B or C.)
