# Bambu LAN capture: idle

Captured 2026-12-07 20:28 with capture_bambu.py v1.

## Printer

- Model (from get_version): `Bambu Lab A1 mini`
- Firmware (ota module): `01.08.01.00`
- Modules: `ota 01.08.01.00`, `esp32 01.16.41.96`, `mc 00.00.34.17`, `th 00.01.07.73`, `ams_f1/0 00.00.08.15`
- TLS: {"cipher": "ECDHE-RSA-AES256-GCM-SHA384", "version": "TLSv1.2"}
- Open TCP ports: [990, 6000, 8883]

## MQTT

- Login: ok. Message counts in 20s: {"info.get_version": 1, "print.push_status": 7}
- Full status (pushall) received: True, 64 top-level fields
- get_version answered: True

## Status

- `gcode_state`: `IDLE`
- `mc_percent`: `0`
- `mc_remaining_time`: `0`
- `layer_num`: `0`
- `total_layer_num`: `0`
- `nozzle_temper`: `20.96875`
- `nozzle_target_temper`: `0`
- `bed_temper`: `19.875`
- `bed_target_temper`: `0`
- `chamber_temper`: `5`
- `print_error`: `0`
- `spd_lvl`: `2`
- `wifi_signal`: `-51dBm`
- `sdcard`: `True`
- `home_flag`: `847201680`
- lights: [{"node": "chamber_light", "mode": "off"}]
- HMS entries: 0
- AMS 0 slot 0: PLA #104831
- AMS 0 slot 1: (empty) #
- AMS 0 slot 2: (empty) #
- AMS 0 slot 3: (empty) #
- external spool: PLA #5B6579

## Camera

- port 6000 JPEG stream: {"header_sample": "6d920300000000000100000000000000", "starts_with_jpeg": true, "frame_size": [1680, 1080], "frames": 7, "seconds": 15.1, "fps": 0.46, "kbytes_per_s": 83, "avg_kbytes_per_frame": 178.1, "first_frame_after_s": 2.31}
- RTSPS 322 open: False
- ipcam settings: `{"ipcam_dev": "1", "ipcam_record": "disable", "timelapse": "disable", "resolution": "1080p", "tutk_server": "disable", "mode_bits": 3}`

## Discovery (SSDP, UDP 2021)

- heard: True 

```
NOTIFY * HTTP/1.1
HOST: 192.0.2.20:1900
Server: UPnP/1.0
Location: 192.0.2.20
NT: urn:bambulab-com:device:3dprinter:1
USN: SERIAL000000000
Cache-Control: max-age=1800
DevModel.bambu.com: N1
DevName.bambu.com: <redacted>
DevSignal.bambu.com: -47
DevConnect.bambu.com: lan
DevBind.bambu.com: free
Devseclink.bambu.com: secure
DevVersion.bambu.com: 01.08.01.00
DevCap.bambu.com: 1
```
