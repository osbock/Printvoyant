# PrusaLink capture: idle

Captured 2026-12-07 20:35 with capture_prusalink.py v1.

## Printer

- /api/version: {"api": "2.0.0", "server": "2.1.2", "text": "PrusaLink", "firmware": null, "original": null}
- /api/v1/info: {"nozzle_diameter": 0.4, "mmu": false, "min_extrusion_temp": 170}
- Auth without credentials: {"http_status": 401, "www_authenticate": "Digest realm=\"Printer API\", nonce=\"df212e850000009d\", stale="}; used: API key
- Open ports: [80]

## Endpoints

| Endpoint | HTTP | ms |
|---|---|---|
| `/api/version` | 200 | 42 |
| `/api/v1/info` | 200 | 27 |
| `/api/v1/status` | 200 | 32 |
| `/api/v1/job` | 204 | 25 |
| `/api/v1/storage` | 200 | 36 |
| `/api/v1/cameras` | 404 | 19 |
| `/api/v1/transfer` | 204 | 24 |
| `/api/printer` | 200 | 40 |
| `/api/job` | 200 | 48 |
| `/api/connection` | 404 | 30 |

## Status

- printer: `{"state": "IDLE", "temp_bed": 20.2, "target_bed": 0.0, "temp_nozzle": 22.0, "target_nozzle": 0.0, "axis_z": 0.0, "axis_x": -1.0, "axis_y": -4.0, "flow": 100, "speed": 100, "fan_hotend": 0, "fan_print": 0}`
- job: `null`
- storage: `{"path": "/usb/", "name": "usb", "read_only": false}`
- cameras: `{}`
- status poll: 5 requests, response [30, 44, 44, 50, 90] ms
