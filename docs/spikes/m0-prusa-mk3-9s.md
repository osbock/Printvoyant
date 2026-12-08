# M0 spike: Original Prusa MK3.9S over PrusaLink

Date: 2026-12-07. Read-only: HTTP GETs only. Printer was **idle** with no
job. Captured with [`tools/capture_prusalink.py`](../../tools/capture_prusalink.py);
fixtures in [`test/fixtures/prusalink/mk3_9s/`](../../test/fixtures/prusalink/mk3_9s/).

## Connection and auth

| Item | Result |
|---|---|
| API | PrusaLink, `/api/version`: api `2.0.0`, server `2.1.2`, `capabilities.upload-by-put` |
| Ports | 80 only (no camera ports, no HTTPS) |
| Auth | Without credentials: `401` with `WWW-Authenticate: Digest realm="Printer API"`. The **API key** (`X-Api-Key`) also works. Support both. |
| Firmware version | Not reported by the v1 API (`/api/version` `firmware: null`). Show the PrusaLink API version instead. |
| Discovery | Host name resolves over mDNS (`<name>.local`), but no `_prusa-link._tcp` / `_octoprint._tcp` / `_http._tcp` service was seen. Manual entry. |

### Slow `.local` lookups (important)
By host name every request took **~5 s**; by IP, **20 to 90 ms**. The time is
all in name lookup (`time_namelookup` 5.0 s), most likely an IPv6 (AAAA)
query timing out before the IPv4 answer is used. Seen on macOS; Android
handles `.local` differently, but the app should not depend on it:
- Resolve a `.local` name **once** (Android NSD / mDNS), keep the IP, and
  reuse it; re-resolve only when the IP stops answering.
- Let the user enter either an IP or a name; show which IP is in use.
- This applies to every driver, not only Prusa.

## Endpoints

| Endpoint | Idle result |
|---|---|
| `/api/v1/info` | 200: `nozzle_diameter`, `mmu`, `serial`, `hostname`, `min_extrusion_temp` |
| `/api/v1/status` | 200: `printer` (state, temps, axes, flow, speed, fans) and `storage`; `job` only while printing |
| `/api/v1/job` | **204 No Content** when idle |
| `/api/v1/storage` | 200: one USB storage (`/usb/`) |
| `/api/v1/files/usb/` | 200: 102 files, each with `name` (8.3 short name), `display_name`, `m_timestamp`, `refs` (`icon`, `thumbnail`, `download`) |
| `/api/v1/transfer` | 204 when no upload is running |
| `/api/v1/cameras` | **404**: no camera API on this printer |
| `/api/printer` (legacy) | 200: OctoPrint-style state flags and `telemetry.material` (**`PLA`**) |
| `/api/job` (legacy) | 200 |

Status polling every 2 s by IP: 20 to 90 ms per request. Polling at 2 to 5 s
while the app is open is cheap.

## Status mapping (`/api/v1/status` → `PrinterStatus`)

| PrinterStatus | Source |
|---|---|
| state | `printer.state`: seen `IDLE`; PrusaLink also uses `PRINTING`, `PAUSED`, `FINISHED`, `STOPPED`, `ERROR`, `ATTENTION`, `BUSY`, `READY` **(verify while printing)** |
| temps | `temp_nozzle` / `target_nozzle`, `temp_bed` / `target_bed` |
| speed, flow, fans | `speed`, `flow`, `fan_hotend`, `fan_print` |
| job | `job` in status, and `/api/v1/job` (progress, time printing / remaining, file) **(verify while printing)** |
| filament | Type only: legacy `/api/printer` `telemetry.material` (`PLA`). No colour. |
| thumbnail | file `refs.thumbnail` → PNG (~35 to 60 KB). `refs.icon` returned **404** for all 12 recent files (the slicer embeds only the large size), so use `thumbnail`. |

## Camera

None (`/api/v1/cameras` 404, no camera ports), as expected (R12). A camera
for this printer will be a separate generic camera (Thingino Wyze, later).

## Still to do on the MK3.9S
- Capture `--label printing` (and paused if it happens) for job fields,
  state names and progress/time units.
- Check the job's thumbnail ref while printing.
- Pause/resume/stop in M3, not in M0.
