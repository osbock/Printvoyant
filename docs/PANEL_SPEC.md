# Printvoyant Panel: Product & Technical Spec

Status: **Draft v0.1** (2026-12-19): idea and requirements gathering, nothing built yet.
Owner: Kevin
Working name: **Printvoyant Panel** (may change).

An Android app that does most of what a printer's own touchscreen does,
over the local network, so a phone or tablet mounted on or right next to
the printer can serve as an extra control panel. To start with it is
modelled on the **Snapmaker U1** front panel: the same pages and the same
way around them (P3, P7), but **made to be read easily** from where you
stand (P6), which the U1's dim, low-contrast screen is not. It shares the printer drivers and status model with
Printvoyant ([SPEC.md](SPEC.md)) and is built from the same repository as
its own flavor and store listing, like the TV app (SPEC.md §6.5).

Printvoyant itself stays **monitoring first**: full control remains a
non-goal there (SPEC.md §1). Full control is the goal here.

---

## 1. Goals and non-goals

### Goals
- **Work like the U1's own screen** (P3, P7): the same pages, the same
  way to reach them, the same groups and order of controls, flows and
  confirmations, so someone who knows the U1 panel needs nothing new to
  learn. Where the U1's navigation and this spec's general ideas disagree,
  the U1 wins.
- **Readable first** (P6): legible at a glance from standing height, from
  an angle and at arm's length, without bending down to the screen. Where
  the U1's look (colours, contrast, type size, density) hurts that, the
  panel departs from it (§6.0).
- Control a printer from a phone or tablet the way its touchscreen does:
  home, jog, temperatures, fans, speed and flow, Z offset, extrude and
  retract, load and unload filament, light, macros, emergency stop.
- **Mounted at the printer** (P4): one printer per device, opened at start,
  screen kept on. The person using it can see the printer, so the main
  screen has **no camera view** (P5).
- Work on the LAN with no cloud, like Printvoyant (Tailscale counts as LAN, R6).
- Any tablet or phone size and aspect ratio (P7): the U1's 480×320 is not
  a target. Pages reflow to the device, keeping the U1's arrangement where
  it fits (left column of main buttons, tabs on top).
- Reuse Printvoyant's drivers, so a printer that works in Printvoyant works
  here, and control code added for the panel can be used by Printvoyant's
  job controls (R7) too.

### Non-goals (for now)
- Slicing or uploading files. Starting a print from a file already stored
  on the printer is in scope, as in Printvoyant (SPEC.md §6.3).
- Editing Klipper config files or flashing firmware. Mainsail and Fluidd do this.
- **Snapmaker's own artwork.** The layout and flows follow the U1 screen,
  but icons, images, fonts and logos are drawn or picked for this app
  (Material icons or our own), and the app is not named or branded as a
  Snapmaker product. The project is open source and on Play (R13, R16), so
  no Snapmaker assets go in the repo.
- Other printers' screens, at first. Klipper, Bambu and Prusa printers
  other than the U1 come later with the same U1-shaped screens, each part
  shown only when the printer supports it (§5).
- Using it away from the printer: Printvoyant is the app for that.
- iOS and macOS. Android only until it proves itself (see §9).
- Background service or notifications. Printvoyant covers watching.

---

## 2. Requirements notes (running log)

Newest last. `P` numbers are this app's own; `R` numbers refer to SPEC.md §2.

| # | Date | Note |
|---|------|------|
| P1 | 2026-12-19 | A separate Android app that copies most of a printer's front panel, over the local network, as an extra control panel on a phone or tablet. |
| P2 | 2026-12-19 | Lives in the Printvoyant repo with its own spec (this file), not a new repo. Shares drivers and cameras with Printvoyant. |
| P3 | 2026-12-19 | At first, at least, it should look as much like the **Snapmaker U1** front panel as possible. |
| P4 | 2026-12-19 | Meant to be attached to the printer or very near it. |
| P5 | 2026-12-19 | No camera view on the front (main) screen. |
| P6 | 2026-12-19 | **Optimise for readability.** The U1 panel is liked for its simplicity and is fairly intuitive, but very hard to read: the stock LCD is dim, and low-contrast choices like blue buttons on black can only be seen from straight in front, which means bending down. |
| P7 | 2026-12-19 | Aspect ratio and resolution needn't match the U1. Navigation should stay much the same. |

---

## 3. What is shared, what is new

| Area | Shared from Printvoyant | New for the panel |
|---|---|---|
| Printer drivers | Connect, auth, TLS pinning, status stream (`lib/drivers/printer/*`) | Control commands and their capabilities (§4) |
| Status model | `PrinterStatus` (SPEC.md §3.3) | Fields controls need: homed axes, position, speed and flow factors, Z offset, fan speeds, temperature limits, macros (§4.4) |
| Cameras | MJPEG, snapshot, WebRTC, Creality WebRTC, RTSP, Bambu port 6000 | Not on the home screen (P5); at most an optional page later (§6.3) |
| Printer setup | Add/edit form from `configSchema`; Send to TV pairing (SPEC.md §6.5) | The panel can receive printers from the phone or Mac app the same way |
| Files | List, details, start print, delete (SPEC.md §6.3) | None expected |
| App shell | Theme, storage, secure storage | Panel UI under `lib/features/panel/`, chosen by `appFlavor` |

**Build**: a `panel` Android flavor next to `phone` and `tv`:
`flutter run --flavor panel`, app ID `io.github.osbock.printvoyant.panel`,
launcher name "Printvoyant Panel" (verify the name is free on Play). The
screen stays on while it is open (MainActivity). On platforms without
flavors, `--dart-define=PANEL=true` starts the panel instead of
Printvoyant (for trying it on a Mac). Code: `lib/features/panel/`.

**Releases (decided 2026-12-22)**: from the first pre-release after 0.0.7,
the panel's APKs go on the GitHub releases page with the phone and TV ones:
`printvoyant-panel-<version>-arm64.apk` and `-arm32.apk`, built by
`tool/android_release.sh`. For the release notes: "**Printvoyant Panel
(new):** a control panel for an Android phone or tablet mounted at one
printer, laid out like the Snapmaker U1's screen. It is a separate app and
installs next to Printvoyant. Tried on a Snapmaker U1 only. Controls are
off until you turn on Allow controls in its Settings." Before that release:
run the three calibrations from the panel, or say in the notes that they
are untested.

**Orientation (2026-12-22)**: a phone in a tilted holder can't tell which
way it is held and may start the wrong way up. A small button at the right
of home's top bar, and beside the back arrow on the print page (which opens
by itself during a print), turns the panel to the other of landscape and
portrait and locks it there. Landscape allows either side up. Holding the
button goes back to following the phone, the default. Its icon shows which
of the three is on. Kept as `orientation` (`auto`, `landscape`, `portrait`)
in `panel.json` and applied before the first page shows. Code:
`panel_orientation.dart`. Android 16 may ignore the lock on tablets
(600 dp and wider); not tried on one.

**Skeleton (2026-12-19)**: the panel picks its printer (or adds one with
Printvoyant's form) and remembers it in `panel.json`. Home has the U1
arrangement: top bar (mounted toolhead with a dialog for all four, bed,
chamber, Online/Offline in words), Controls, Settings and Messages down
the left, the filament slots, and a state/job card with Start (opens the
file list). Controls has the Control, Toolheads and Movement tabs showing
the printer's values. Filament, Settings (printer, use a different
printer) and Messages are there too. Nothing sends a command yet: that
comes with §4 in P-M1. High-contrast dark theme only (amber accent);
the light theme is still to do. If the panel later needs iOS/macOS, or
the shared code gets crowded, move models and drivers into a package in a
Dart pub workspace (`packages/printvoyant_core`) with two apps on top. Same
repository either way.

---

## 4. Control model

### 4.1 Capabilities
The panel shows a control only when the session reports its capability,
just as Printvoyant does with `Capability` (`lib/core/printer_driver.dart`).
New capabilities, each one checked per connected session, not per driver
type:

| Capability | Meaning |
|---|---|
| `home` | Home all axes, or X/Y/Z separately |
| `jog` | Relative moves on X/Y/Z with a chosen step |
| `setTemps` | Set targets for nozzles, bed, chamber |
| `fans` | Set part, auxiliary and chamber fan speeds |
| `speedFactor`, `flowFactor` | Speed and flow overrides (M220/M221 or the printer's own levels) |
| `zOffset` | Babystep Z during a print, and save it where the printer allows |
| `extrude` | Extrude and retract a set length on the active tool |
| `filamentLoadUnload` | Load and unload, per tool or AMS/CFS slot |
| `toolChange` | Pick the active tool (multi-tool printers) |
| `motorsOff` | Turn the steppers off |
| `macros` | List and run the printer's macros |
| `console` | Send a G-code line and see replies |
| `emergencyStop` | Stop at once (Klipper then needs a firmware restart) |
| `restart` | Klipper and firmware restart |

Light, pause, resume, cancel and start print already exist.
Added since, as built: `clearJob` (Completed), `skipObjects`,
`printOptions` (start with the U1's options), `filamentLoadUnload`,
`filamentEdit`, `levelBed`, `calibrateVibration`, `calibrateOffsets`. Not built yet:
`zOffset`, `extrude`, `toolChange`, `macros`, `console`, `flowFactor`.
§5.1.1 says when the Klipper driver offers each.

### 4.2 Commands
Rather than one enum value per control, the session gets one entry point
with typed commands, so each driver can map them to its protocol:

```
sealed class ControlCommand
  Home(axes)  Jog(axis, mm, feed?)  SetTarget(heaterId, °C)
  SetFan(fanId, 0..1)  SetSpeedFactor(f)  SetFlowFactor(f)
  BabystepZ(mm)  Extrude(mm, feed?)  LoadFilament(slot)  UnloadFilament(slot)
  SelectTool(i)  MotorsOff  RunMacro(name, params)  SendGcode(line)
  EmergencyStop  FirmwareRestart
  As built (2026-12-20) also: SetLight(on)  ClearJob  SkipObjects(names)
  SetFilament(tool, type, subtype, vendor, color)  LevelBed
  CalibrateVibration  OffsetCalibration(action, tool); not built: BabystepZ, Extrude, SelectTool,
  RunMacro, SendGcode, SetFlowFactor. Their Klipper mapping is §5.1.1.

PrinterSession.control(ControlCommand) → Future<void>, throws a
ControlRejected(reason) the UI shows as is
```

Printvoyant's `JobCommand` could later become part of this, so both apps
share one path.

### 4.3 Always show the printer's state, never a guess
The printer's own screen, Mainsail and other apps can change the same
values at any time. Controls show what the printer reports and change only
when the printer reports the change. While a command is on its way, the
control shows it is pending, with no optimistic value.

### 4.4 Status the panel needs
Extensions to `PrinterStatus`, filled where the printer reports them:
`homedAxes`, `position` (x/y/z), `speedFactor`, `flowFactor`, `zOffset`,
`fans: [{id, name, speed, settable}]`, per-heater `minTemp`/`maxTemp`,
`macros: [{name, description?, params?}]`, `extruderCanExtrude` (hot enough),
`printerBusy` (homing, calibrating, loading).

---

## 5. By protocol

Facts here come from prior knowledge of these APIs. Items marked
**(verify)** need checking on a real printer before coding on them, as in
SPEC.md §4.

### 5.1 Klipper / Moonraker (U1, K2, any Klipper)
Nearly the whole front panel is possible. KlipperScreen itself is only a
Moonraker client.
- **Commands**: `printer.gcode.script` for G28, `G91`/`G1` jogs, `M104`/`M140`
  or `SET_HEATER_TEMPERATURE`, `M106`/`SET_FAN_SPEED`, `M220`/`M221`,
  `SET_GCODE_OFFSET Z_ADJUST=… MOVE=1`, `M18`. `printer.emergency_stop`,
  `printer.firmware_restart`, `printer.restart`.
- **Status**: add `gcode_move` (speed and extrude factors, homing origin),
  `toolhead.homed_axes` and position, `fan`, `fan_generic *`,
  `heater_fan *`, `output_pin *`, `idle_timeout` to the subscription.
  Temperature limits and fan names from `configfile.settings`.
- **Macros**: from `printer.objects.list` (`gcode_macro *`). Names starting
  with `_` are hidden, as Mainsail and Fluidd do. Parameters and
  descriptions where Klipper reports them **(verify)**.
- **Console**: `notify_gcode_response` for replies, `server.gcode_store`
  for history.
- **Snapmaker U1**: four toolheads (`extruder`, `extruder1..3`). The
  screen's filament and toolhead functions probably map to Snapmaker
  macros and objects (`filament_feed`, `filament_detect`,
  `machine_state_manager`) **(verify)**: capture what the touchscreen sends
  on stock firmware and on paxx12 before building them.
- **U1, read on the printer (2026-12-19)**: the light is `led cavity_led`
  (white channel; on when any channel is above 0, set with `SET_LED`).
  Part fans: `fan` cools toolhead 1, `fan_generic e1_fan..e3_fan` the
  others; the panel sets the mounted toolhead's fan by name, not through
  `M106`'s mapping (confirmed on toolhead 4, 2026-12-19). Other settable fans: `cavity_fan`, `exhaust_fan`,
  `circulation_fan` (the purifier has its own object). `heater_fan`s run
  themselves. Limits: nozzles 300°C, bed 100°C; travel X 0–271, Y 0–335,
  Z −6–275. No `T0`–`T3` macros (tool change is Snapmaker's own command)
  **(verify)** before offering it.
- **U1 filament, as its screen sends it** (from `gui.log`, §6.1). Each
  step goes out when Klipper has answered the one before:
  - Load: `AUTO_FEEDING_BATCH ACTION=START`, then
    `… ACTION=DOING EXTRUDER=n LOAD=1` (about 75 s: picks the toolhead,
    heats, feeds from the feeder), then `… ACTION=STOP`.
  - Unload: `START`, `… DOING STAGE=prepare EXTRUDER=n UNLOAD=1` (picks
    and heats, about 30 s), `… DOING STAGE=doing EXTRUDER=n UNLOAD=1`
    (about 35 s), `STOP`. Unloading several at once adds `NEXT_EXTRUDER=m`
    to each prepare; the panel does one toolhead at a time.
  - **Loaded or not** (2026-12-19, from `gui.log` and watching the screen):
    the screen goes by the toolhead sensor `filament_motion_sensor
    eN_filament` and the feeder's `filament_feed left|right` →
    `extruderN.channel_state` (`load_homing|picking|feeding|heating|
    extruding|flushing|finish`, `unload_homing|picking|heating|heat_finish|
    doing|finish`, `preload_*`, `wait_insert`, `*_fail`). After
    `unload_finish` the filament is out of the hot end but still in the
    head, and Loading Mode calls it unloaded; the sensor clears only once
    it is pulled out. `print_task_config.filament_exist` is the editor's
    setting and stays true, so the panel doesn't use it on the U1.
  - Pushing filament into a feeder starts `preload_*` by itself; it ends at
    `preload_finish` (in the feeder, not the head).
  - Edit: `SET_PRINT_FILAMENT_CONFIG CONFIG_EXTRUDER=n VENDOR=Generic
    FILAMENT_TYPE=PLA FILAMENT_SUBTYPE='Silk'`, then
    `SET_PRINT_FILAMENT_CONFIG CONFIG_EXTRUDER=n FILAMENT_COLOR_RGBA=F4C032FF`.
    Brands are Generic and Snapmaker; the material list is in
    `panel_filament_page.dart`.
- **Creality K2**: CFS filament probably in `box` (SPEC.md §4.1.2), and
  load/unload possibly through Creality macros or a separate service
  **(verify)**. Old Moonraker (API 1.0.5): check that everything above exists.

### 5.1.1 What the panel sends on Klipper, command by command
The reference for building the panel on another platform: everything the
panel's Klipper/Moonraker driver sends, as built and tried on the U1
(`moonraker_mapper.dart`, `moonraker_driver.dart`). Everything goes over
Moonraker's WebSocket JSON-RPC (`/websocket`); `printer.gcode.script
{script}` answers only once the G-code has run, or with an error whose
message (less a leading `!! `) is shown as is. Where a U1 sequence is
copied, §5.1 and §6.2 say what the U1's screen sent.

**Status.** Subscribe with `printer.objects.subscribe` to these objects
when `printer.objects.list` has them, with these fields (all fields where
none are named): `webhooks`, `print_stats`, `display_status`,
`virtual_sdcard` (`progress`, `is_active`, `file_path`), `toolhead`
(`extruder`, `homed_axes`; plus `position`, `axis_minimum`,
`axis_maximum` only while the Movement page is open), `heater_bed`,
`extruder`…`extruderN`, `heater_generic *`, `temperature_sensor *`,
`gcode_move` (`speed_factor`), `fan` (`speed`), `fan_generic *` (`speed`),
`led *` (`color_data`), `pause_resume`, `machine_state_manager`,
`print_task_config` (`filament_exist`, `filament_type`,
`filament_sub_type`, `filament_color_rgba`, `filament_vendor`,
`extruder_map_table`), `filament_motion_sensor *` (`filament_detected`),
`filament_feed *`, `purifier` (`power_detected`, `mode`), `exclude_object`
(`objects`, `excluded_objects`, `current_object`), `bed_mesh`
(`progress`), `extruder_offset_calibration` (`calibration_step`). Heater limits come once from `configfile.settings`
(`max_temp`).

**Capabilities**, decided from `printer.objects.list` on connect:

| Capability | Offered when |
|---|---|
| home, jog, setTemps, speedFactor, motorsOff, clearJob, emergencyStop, restart | always on Klipper |
| fans | `fan` or any `fan_generic *` |
| skipObjects | `exclude_object` |
| filamentLoadUnload | `gcode_macro AUTO_FEEDING_BATCH` |
| filamentEdit, printOptions | `print_task_config` |
| levelBed | `bed_mesh` and `print_task_config` (the U1's plate check and nozzle clean) |
| calibrateVibration | `gcode_macro SHAPER_CALIBRATE` and `print_task_config` (the U1's macro saves without a restart) |
| calibrateOffsets | `extruder_offset_calibration` and `gcode_macro _EXTRUDER_OFFSET_ACTION_PRESTART` |

No control is offered until "Allow controls" is on in the panel's Settings
and the printer is connected. Home, jog, motors off, filament load, unload
and edit, and both calibrations are also refused while a job is printing
or paused ("Not while printing") and while the printer reports itself busy.
Heaters, fans, speed, light, skip and the job buttons work during a print.

**One G-code script each** (`printer.gcode.script`; a slow answer is not a
failure: wait 120 s for Home, 30 s for the rest, then treat it as queued):

| Command | Sent | Checked first |
|---|---|---|
| Home (all, or some of X/Y/Z) | `G28` or `G28 X Y` | |
| Jog axis by mm | `SAVE_GCODE_STATE NAME=printvoyant_jog`, `G91`, `G1 X<mm> F6000` (Z: `F600`), `RESTORE_GCODE_STATE NAME=printvoyant_jog`, one script, lines joined by `\n` | axis homed, else "Home X first"; the move is cut short at `axis_minimum`/`axis_maximum`, and refused when already there ("X is at its limit") |
| Set heater target | `SET_HEATER_TEMPERATURE HEATER=<name> TARGET=<°C>`; name is `extruder`…`extruderN`, `heater_bed`, or the `heater_generic` whose name has chamber or cavity (without the prefix) | 0 to `max_temp` |
| Part fan of toolhead 1 | `M106 S<0–255>` | |
| Other fans | `SET_FAN_SPEED FAN=<fan_generic name> SPEED=<0–1>` | the fan exists |
| Top cover fans (U1, when `purifier.power_detected`) | not G-code: `printer.control.purifier {fan: exhaust\|inner, speed: 0–100}` for `exhaust_fan`/`circulation_fan` | |
| Speed factor | `M220 S<percent>` | above 0 |
| Light | `SET_LED LED=<name> RED=v GREEN=v BLUE=v WHITE=v`, v 1 or 0; the `led` whose name has cavity, chamber, light or case, else the only `led` | |
| Motors off | `M84` | |
| Clear a finished or cancelled job (Completed) | `SDCARD_RESET_FILE` | |
| Skip objects | `EXCLUDE_OBJECT NAME=<name>` per object, one script; names exactly as `exclude_object.objects` lists them, unquoted | each name is in the list and has no spaces |
| Filament settings (U1) | `SET_PRINT_FILAMENT_CONFIG CONFIG_EXTRUDER=<0–3> VENDOR=<v> FILAMENT_TYPE=<t> FILAMENT_SUBTYPE='<s>'` then, in the same script, `SET_PRINT_FILAMENT_CONFIG CONFIG_EXTRUDER=<n> FILAMENT_COLOR_RGBA=<RRGGBBFF>`; vendor, type and subtype keep only letters, digits, space and `+._-` | toolhead exists |

**JSON-RPC calls, not G-code**: emergency stop `printer.emergency_stop`;
firmware restart `printer.firmware_restart`; pause, resume, cancel
`printer.print.pause` / `.resume` / `.cancel`; start without options
`printer.print.start {filename}`; start with the U1's options
`server.files.start_local_print {type: "gcode", path, print_plate: 0,
options: {map_table: [[i, tool]] for i 0–31 (unmapped: i for i below the
toolhead count, else 0), bed_level: 0|1, time_lapse_camera: 0|1,
flow_calibrate: 0, flow_calibrate_extruders: [], end_unload_filament: [0]
× toolheads}}` (WebSocket only; over HTTP Moonraker answers "Method not
found for transport HTTP").

**Step lists.** Each step is its own `printer.gcode.script`, sent once
the one before has answered. The **last step is a clean-up that is also
sent if a step fails** (then the failure is shown). If a step outlasts its
wait (5 min for filament, 20 min for calibrations), nothing more is sent,
since the clean-up would cut it short, and the panel says "Still going on
the printer: check its screen".

- *Load filament, toolhead n (0–3)*: `AUTO_FEEDING_BATCH ACTION=START`;
  `AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=n LOAD=1`;
  clean-up `AUTO_FEEDING_BATCH ACTION=STOP`.
- *Unload filament*: `AUTO_FEEDING_BATCH ACTION=START`;
  `AUTO_FEEDING_BATCH ACTION=DOING STAGE=prepare EXTRUDER=n UNLOAD=1`;
  `AUTO_FEEDING_BATCH ACTION=DOING STAGE=doing EXTRUDER=n UNLOAD=1`;
  clean-up `AUTO_FEEDING_BATCH ACTION=STOP`.
- *Heated bed leveling*: `M140 S55`; `G28` unless `homed_axes` has x, y
  and z; `T0 A0`; `DETECT_BED_PLATE PRESENCE=1`; one script of these lines:
  `G90`, `G0 Z10 F10000`, `ROUGHLY_CLEAN_NOZZLE_WITH_DISCARD`,
  `G0 Z5 F10000`, `FINELY_CLEAN_NOZZLE_STAGE_1`, `G0 Z5 F10000`,
  `ROUGHLY_CLEAN_NOZZLE`, `G0 Z5 F10000`, `FINELY_CLEAN_NOZZLE_STAGE_2`,
  `M83`, `M109 S130`, `M190 S55`, `M106 S0`, `G90`, `G0 Z5 F10000`,
  `MOVE_TO_DISCARD_FILAMENT_POSITION`, `INNER_CUTOFF_BASE_DISCARD`,
  `INNER_ROUGHLY_CLEAN_NOZZLE_BASE_DISCARD` (twice),
  `MOVE_TO_XY_IDLE_POSITION_EXTRUDER`; `BED_MESH_CALIBRATE`; clean-up
  `M140 S0` and `SET_HEATER_TEMPERATURE HEATER=extruder TARGET=0`.
  Differences from the U1's screen: the bed goes on with `M140 S55`, not
  `printer.control.bed_temp {temp: 55}`, and the heaters go off at once
  (and after a failure) rather than when OK is pressed. Progress:
  `bed_mesh.progress.probe_state`; a run counts as this run's only once it
  shows preheating, prescanning or probing, since the last run's
  `completed` stays until then.
- *Vibration compensation*: `M107 P2` and `M107` (one script); `G28`
  unless homed; `SHAPER_CALIBRATE`; clean-up `M400`. No progress is
  reported besides G-code responses, so the panel shows elapsed time.
- *Multi-toolhead offset* is not a step list: each
  `EXTRUDER_OFFSET_ACTION_*` command (§6.2) answers at once and the page
  sends the next when `extruder_offset_calibration.calibration_step`
  reaches the step that ends it, or when the user presses Next. Commands:
  `_PRESTART`; `_HEAT TOOL_ID=Tn`; `_AUTO_CLEAN TOOL_ID=Tn
  SAFE_MOVE_Y_POS=250`; `_MANUAL_CLEAN TOOL_ID=Tn`; `_WAIT_COOL TOOL_ID=Tn
  TEMP=140`; `_DETECT_PLATE PRESENCE=0`; `_PROBE_CALIBRATE TOOL_ID=Tn`;
  `_EXIT`, each prefixed `EXTRUDER_OFFSET_ACTION`. Refused while printing.

### 5.2 Bambu Lab, LAN (A1 mini, P1, X1, H2D)
Most of the panel. Developer Mode is already required (R11, R18).
- **Commands** on `device/<serial>/request`: `print.gcode_line` for
  homing, jogs, temperatures and fans; `print.print_speed` levels 1 to 4
  (silent, standard, sport, ludicrous) instead of a free speed factor;
  `system.ledctrl` light (exists); AMS load and unload
  (`print.ams_change_filament`, `print.unload_filament`) **(verify)** on the
  AMS lite. No macros, and no flow factor beyond what G-code allows.
- **Status**: speed level, fan speeds (`cooling_fan_speed`,
  `big_fan1_speed`, `big_fan2_speed`) and AMS trays are already in the
  report; position and homed state probably are not **(verify)**.
- **Busy state**: refuse moves while `gcode_state` is RUNNING or a
  calibration is going on. The printer's own refusal is not guaranteed.

### 5.3 PrusaLink (MK3.9S, MK4, Core One, XL, MINI)
Little more than Printvoyant already does: pause, resume, stop, files,
start. PrusaLink's v1 API has no way to send G-code as far as known
**(verify)**, so no jogging, temperatures, fans or filament. The panel
shows the printer with its status, job controls and files, and says
plainly that the rest needs the printer's own screen.

---

## 6. Screens

The screens **follow the U1 front panel's structure** (P3, P7): the same
home screen, the same pages reached the same way, controls in the same
groups and order, the same wording, and the same confirmations. They do
**not** follow its look: colours, contrast, sizes and density are chosen for
readability (P6, §6.0).

### 6.0 Visual design: readable first (P6)
What makes the U1 hard to read, from the capture (§6.1): a dim panel, grey
labels on dark grey cards, a blue accent on black for selected and primary
controls, small secondary text, and a 3.5-inch-class screen seen from
above at an angle. The panel's rules:
- **Contrast**: all text and icons at least **7:1** against their
  background (WCAG AAA), status values included. No mid-grey text for
  anything you need to read; labels are dimmer than values only by size or
  weight, not by dropping contrast.
- **Selected and primary are bold, not only coloured**: a selected tab or
  step is a filled bright block with dark text (or an outlined one with a
  thick border), never only a blue tint. Toggles show ON/OFF in words.
- **Big values**: temperatures, progress and time left are the largest
  text on screen, readable from about **1 m** on the chosen device. Labels
  stay large enough to read at that distance too.
- **Fewer, larger things per page** where the device is small: the U1's
  groups stay together, but a page may scroll or split rather than shrink.
- **Theme**: a high-contrast dark theme (true black background, near-white
  text, a bright accent such as amber or light cyan) and a **light theme**
  (dark text on white), which is often easier to read on a bright tablet
  from an angle. Chosen in panel settings; light may become the default
  after trying both at the printer.
- **Brightness**: keep the screen on and allow full brightness while the
  app is open (panel setting), since the device lives at the printer.
- **Colour never alone**: states (heating, at target, error, disabled)
  have a word or icon as well as a colour. Filament colour circles get a
  contrasting outline so white, black and dark filaments show on any
  background.
- **Touch targets** at least 48 dp, larger for jog and temperature buttons,
  with space between destructive and ordinary buttons.
- **Viewing angle**: the device may be mounted below eye level. Prefer
  devices with IPS or OLED screens, and design so nothing depends on
  subtle shades that wash out at an angle.
- Check every page on a real device at the printer, standing, before
  calling a milestone done.

### 6.1 Capturing the U1 screen (P-M0)
**Pages captured 2026-12-19** on Kevin's U1 (paxx12 firmware, idle, all
heaters off) through paxx12's screen mirror. `/screen/snapshot` gives a
PNG of the touchscreen, and `POST /screen/touch?a=down|move|up&x=…&y=…`
sends real touches in screen pixels. Only navigation was pressed: nothing
that homes, moves, heats, extrudes, calibrates, prints or changes a
setting. Afterwards every heater target was 0, the fan was off, and no axes
were homed. Screenshots are kept locally, **not committed** (§1).

- **Screen: 480×320, landscape (3:2)**, dark theme: black background,
  dark grey rounded cards, white text, grey secondary text, one blue
  accent (selected tab, primary buttons, toggles on). This look is what
  §6.0 moves away from. Back is a `<` at the
  top left of every page, with the page title centred.
- **Still to do**:
  - **What each control sends.** Moonraker's G-code store does **not**
    see the screen's commands, but the screen's own log does: Moonraker's
    `logs` root serves `gui.log`, which records every button press and the
    JSON-RPC message it sent (`Btn Click: …`, `send_socket_data … {…}`).
    Press the button on the U1, then read the end of `gui.log`. Found so
    far (2026-12-19): homing `G28`; X/Y jogs as absolute `G90` / `G1 X… F1800`;
    the light as Snapmaker's own `printer.control.led {name: cavity_led,
    white: 0|1}`; filament load, unload and edit (§5.1). Extrude/retract,
    tool change and the top cover were never pressed, so not yet known.
    The log also holds the printer's serial number and file names: read it
    locally, never commit it.
  - The **Start** page (file list), and each calibration and maintenance
    page past its list.
  - **Camera** and **LAN** icons in the top bar.
  - **Screen dimming** after Screen Timeout.

### 6.2 U1 pages (as captured)
Positions are for the 480×320 screen. They describe the U1's arrangement, which the panel keeps where it fits; sizes and colours follow §6.0.

**Top bar** (every home view, about 45 px): toolhead badge (number of the
mounted toolhead) with nozzle size and its temperature, e.g. `④ 0.4 | 23°C`,
and a chevron. Then bed temperature, chamber temperature, and on the right
camera, LAN and Wi-Fi icons. The chevron opens a dropdown listing all four
toolheads (`① 0.4 | 23°C` …), the mounted one marked with a green dot.

**Home**:
- Left column, three square buttons: **Controls** (sliders icon),
  **Settings** (hexagon icon), **Device Assistant** (tray icon).
- Top right card: **filament**, four slots each with material (`PLA`) over a
  coloured circle numbered 1–4. Tapping it opens Filament.
- Main card: a message (idle: "Let's make something wonderful.") and a big
  blue **Start** button bottom right. During a print the U1 shows its
  Print page instead (below). **No camera** (P5 matches the U1).

**Start** (captured 2026-12-20):
- **Local** and **USB** tabs over a grid of the files' pictures, three
  across, names under them; ⋮ offers Export to USB and Delete.
- A file opens **Filament Setup**: the picture, name and time on the left;
  one row per filament the file uses (colour bar, type, grams, the
  toolhead's numbered circle). A row opens **Select Toolhead**: the four
  toolheads with their filament, one ticked. **Next** at the top right.
- **Print Preferences**: Dynamic Flow Calibration (off), Heated Bed
  Leveling (on), Time-lapse (off), and **Print**, which sends
  `server.files.start_local_print {type: gcode, path, print_plate: 0,
  options: {map_table: [[filament, toolhead]] × 32, bed_level,
  time_lapse_camera, flow_calibrate, flow_calibrate_extruders: [],
  end_unload_filament: [0,0,0,0]}}`. What flow calibration sends when on is
  not known yet, so the panel leaves it out.
- A finished print shows **Completed** and **Reprint** under the job card
  (nothing else); Completed sends `SDCARD_RESET_FILE` and goes home.
  Reprint asks "Re-printing will use the same toolhead and filament.", then
  opens Print Preferences for that file, which starts it as above with the
  last job's `map_table` (`print_task_config.extruder_map_table`). After a
  cancel the U1 goes straight home.
- The panel follows this, without USB, and asks that the plate is clear
  before Print, as everywhere a print starts from this app.

**Print** (captured 2026-12-20 during a print; opens by itself when a print
starts, `< Home` at the top left):
- Card: the file's picture, a ring with the percentage, file name, layer
  (`2/21`), `Remaining 0h18m`, and under it the mounted toolhead, bed and
  chamber temperatures. Messages such as "Bed detecting…" and "Resuming
  print…" drop over the top.
- Four buttons: **Skip Objects**, **Controls** (the same three tabs as when
  idle), **Pause**/**Resume** (orange) and **Stop** (red). Stop was not
  pressed, so whether it asks first is not known.
- Pause and resume act at once, with no question: `printer.print.pause` and
  `printer.print.resume`. Pausing parks the toolhead and lets the nozzle cool
  to 40°C; resuming reheats it, about 25 s, with both buttons greyed.
- *Skip Objects* (captured 2026-12-20): the whole bed with the objects'
  outlines, small and unnumbered; a list of their raw names
  (`MENORAH_CLASSIC.ST…`, cut short) with tick boxes; **Skip**, greyed until
  one is ticked. A ticked object's outline and name turn red. The button is
  greyed until the first layer starts. State is Klipper's `exclude_object`
  (`objects` with `name`, `center`, `polygon`; `excluded_objects`;
  `current_object`); skipping is `EXCLUDE_OBJECT NAME=…`.
  The panel zooms the map to the objects, numbers them on the map and in
  the list, names them plainly ("menorah classic"), marks the one printing
  now and the skipped ones, and asks before skipping. Its Skip button on the
  print page shows only when the print has more than one object. Skipping
  one of four menorahs from a phone was tried on the U1 (2026-12-20).
- *Printing Speed*: a slider that stops at 80, 100, 120 and 150% (its far
  left end was not tried).
- **The U1 offers no flow or Z offset** on these pages.
- What its Controls send: `printer.control.print_speed {percentage}`,
  `printer.control.extruder_temp {temp, index, map}`,
  `printer.control.bed_temp {temp}`, `printer.control.generic_fan {name:
  cavity_fan, speed: 0–100}` (Assist Cooling Fan).
- *Top Cover* (2026-12-20): `ON` and the mode on the card. Its sliders step
  by 20% and send `printer.control.purifier {fan: exhaust|inner, speed:
  0–100}`; state is in `purifier` (`power_detected`, `mode` 0 Idle, 1
  External Circulation) and `fan_generic exhaust_fan|circulation_fan`.
- `gcode_move.homing_origin` is not 0 when nothing was adjusted (Z 0.022
  when idle), so a Z offset control must show its own change, not that value.
- The panel has this page with **Tune**, **Pause**/**Resume** and **Cancel**
  (which asks first); home's job card opens it too.

**Controls**: three tabs, **Control | Toolheads | Movement**, with back at the
left.
- *Control*: 2-column grid of cards (icon, grey label, big value, chevron
  when it opens a page), scrolling:
  - **Heated Bed Temp** `22°C/0°C` opens Heated Bed Temperature.
  - **Printing Speed** `100%` is greyed and doesn't open when idle; it's
    for prints.
  - **Fan Speed** `OFF` opens Fan Speed.
  - **LED Strip** `ON` has a toggle on the card.
  - **Top Cover** `OFF` opens Top Cover.
- *Temperature page* (bed, and "Nozzle N Temperature" for a toolhead): big
  `actual/target` with a pencil, and six buttons in two columns:
  −5/+5, −20/+20, −50/+50 °C (minus ones greyed at target 0). The pencil
  opens a number pad (1–9, 0, backspace) with **Done** at the top right.
- *Fan Speed*: two sliders with 0/25/50/75/100% ticks: **Main Cooling Fan**
  and **Assist Cooling Fan**, each with its % in the label.
- *Top Cover* (top cover accessory): "Current Mode: Idle", then sliders
  with 0–100% in 20% ticks: **Exhaust fan** and **Recirculation fan**.
- *Toolheads*: left, a list Toolhead 1–4 (selected blue, mounted one with a
  green dot). Middle, for the selected toolhead: nozzle type
  ("Nozzle: Standard Flow | 0.4mm"), a **Nozzle Temp.** card that opens its
  temperature page, and **Attach Toolhead** (or **Detach Toolhead** for the
  mounted one). Right, two round buttons: **RETRACT** (up arrow) and
  **EXTRUDE** (down arrow).
- *Movement*: left, step choice **10mm / 1mm / 0.1mm** (selected blue) and
  a **Home** button under it. Middle, a round XY pad (arrows on four sides,
  "XY" in the middle). Right, round **Z up** and **Z down**. Bottom right,
  position `X:227.5 Y:300.5 Z:275.0`.

**Filament** (from the home filament card): four toolhead-shaped cards
(colour circle with number, material, pencil) and two buttons: **Loading
Mode** and **Unloading Mode**.
- *Unloading Mode*: the same four cards, an empty tick circle under each,
  and **Unload** bottom right (blue once one is ticked; ticked cards get a
  green outline and a green tick). Unload opens **Unloading** (✕ at top
  left): a drawing of the toolhead and one line per stage, "Attaching
  Toolhead 3…", "Nozzle 3 heating… 130°C/250°C", "Toolhead 3 - unloading
  filament…", then "All toolheads unloaded. Manually collect the
  filament." with **OK**, back to Unloading Mode.
- *Loading Mode*: green **Loaded** under each loaded toolhead, a tick
  circle under each unloaded one, **Load** bottom right and **Filament
  Loading Guide** bottom left. Load opens **Loading**: "Attaching Toolhead
  3…", "Toolhead 3 - Feeding filament…", "Toolhead 3 - Heating nozzle…
  227°C/250°C", "Extruding from Toolhead 3…", "Toolhead 3 - Purging old
  filament…", then straight back to Loading Mode.
- The panel copies these pages, bigger, with STOP in place of ✕ (what ✕
  sends is not captured) and one toolhead at a time. The pencil opens **Filament Details**:
**Type** (`Generic PLA`) and **Color**, each opening a picker, and **Save**
at the top right.

**Settings** (one scrolling list in grouped cards):
- Account · Wi-Fi (network name) · LAN Mode
- Print Preferences · Device Calibration · Maintenance · Screen Timeout
  (`15minutes`)
- Export Time-lapse
- About · Language (`English`) · Terms of Service
- **Factory Reset** (red)

Within those:
- *Print Preferences*: toggles with explanations. **Auto-Refill**, with a
  checkbox "Allow auto-refill with different colors". **Filament Auto
  Mapping**, **LED Off After Print** and **Air Printing Detection**
  (pause on tangle or clog). Then pages **Auto Loading** and **AI
  Monitoring**.
- *Device Calibration*: toggles to choose **Multi-toolhead Offset
  Calibration**, **Vibration Compensation** and **Heated Bed Leveling**;
  turning one on brings **Start** to the top right.
  *Heated Bed Leveling* (captured 2026-12-20, run once from the U1's
  screen): a page "Detecting PEI sheet position… Estimated time remaining:
  10 minutes" with its own **Start**, which sends, each once the one before
  has finished: `printer.control.bed_temp {temp: 55}`; `G28` if not homed
  (about 85 s); `T0 A0`; `DETECT_BED_PLATE PRESENCE=1`; a nozzle clean
  (`G90`, `ROUGHLY_CLEAN_NOZZLE_WITH_DISCARD`, `FINELY_CLEAN_NOZZLE_STAGE_1`,
  `ROUGHLY_CLEAN_NOZZLE`, `FINELY_CLEAN_NOZZLE_STAGE_2` with Z moves
  between, then `M109 S130`, `M190 S55`, `M106 S0`, the discard moves and
  `MOVE_TO_XY_IDLE_POSITION_EXTRUDER`); `BED_MESH_CALIBRATE`. The printer
  reports `bed_mesh.progress` (`probe_state` preheating for 60 s,
  prescanning, probing 169 points, completed; `current_point`,
  `total_points`, `preheat_remaining_time`). About 11 minutes in all. Then
  "Calibration completed" and **OK**, which turns the bed and nozzle 1
  heaters off (`printer.control.bed_temp {temp: 0}`,
  `printer.control.extruder_temp {temp: 0, index: 0, map: 0}`). No
  SAVE_CONFIG.
  The panel runs the same steps (heaters off by G-code, also after a
  failure), asks that the plate is clear first, and follows
  `bed_mesh.progress`.
  *Vibration Compensation* (captured 2026-12-20, run once from the U1's
  screen): "Vibration Compensation is going to start. This will take about
  5 minutes." and **Start**, which sends `M107 P2`, `M107`, `G28` if not
  homed (about 45 s), then `SHAPER_CALIBRATE` (the U1's macro:
  `SHAPER_CALIBRATE_BASE` and `SAVE_CONFIG RESTART=0`), about 4 minutes.
  Progress shows only as G-code responses ("Calculating the best input
  shaper parameters for x axis", "Recommended shaper_type_x = mzv,
  shaper_freq_x = 53.8 Hz"). The result goes to the config root's
  `snapmaker/input_shaper.json` (`axis_x`/`axis_y`: `type`, `freq`,
  `damping_ratio`); printer.cfg's `[input_shaper]` is left as it was. Then
  "Calibration completed" and **OK**, which sends nothing. That run gave
  X mzv 53.8 Hz (was 54.0) and Y mzv 47.2 Hz (was 47.5), kept.
  The panel sends the same, shows elapsed time while it runs, and says
  when it is done; it doesn't show the new values yet.
  *Multi-toolhead Offset Calibration* (captured 2026-12-20, run once from
  the U1's screen, about 19 minutes; built in the panel 2026-12-20, not
  yet run from it). Unlike the other two there is no
  Start: **opening the page starts it**. Each step below is one
  `printer.gcode.script`, sent when the printer reports the step before
  as done in the Klipper object `extruder_offset_calibration`
  (`calibration_step`, plus `bed_plate_check`, `is_prehoming`,
  `extruderN_last_xyz_result`, `extruderN_nozzle_clean`; with no number
  for toolhead 1, `extruder1`…`extruder3` for the others, as below).
  1. `EXTRUDER_OFFSET_ACTION_PRESTART` → `ready`, `prehoming` (homes, then
     probes the plate's height at X135 Y135), `prehoming_done`. Screen:
     "Homing...".
  2. For each toolhead, Tn = T0…T3 (the step names gain the number: for
     T1 `extruder1_heating`, and so on):
     `EXTRUDER_OFFSET_ACTION_HEAT TOOL_ID=Tn` → `extruder_heating`,
     `extruder_heated` (about 17 s);
     `EXTRUDER_OFFSET_ACTION_AUTO_CLEAN TOOL_ID=Tn SAFE_MOVE_Y_POS=250` →
     `extruder_nozzle_auto_cleaning`, `extruder_nozzle_auto_cleaned`
     (about 7 s; screen "Wiping Nozzle 1...");
     `EXTRUDER_OFFSET_ACTION_MANUAL_CLEAN TOOL_ID=Tn` →
     `extruder_nozzle_clean`: the toolhead comes to the front and the
     screen plays a video of brushing the nozzle with the wire brush, then
     waits for the user's **Next**;
     on Next, `EXTRUDER_OFFSET_ACTION_WAIT_COOL TOOL_ID=Tn TEMP=140` →
     `extruder_wait_cooling`, `extruder_wait_cooled` (about 40 s).
  3. A video asks the user to **remove the build plate** (the nozzles
     touch a sensor in a recess under it); on **Next**,
     `EXTRUDER_OFFSET_ACTION_DETECT_PLATE PRESENCE=0` → `plate_detecting`,
     `plate_detected` (probes twice, about 19 s, and checks the plate is
     off).
  4. For each toolhead, `EXTRUDER_OFFSET_ACTION_PROBE_CALIBRATE
     TOOL_ID=Tn` → `extruder_calibrating`, `extruder_calibration_done`
     (about 2.5 minutes each). Screen: four toolhead pictures, "Calibrating
     Toolhead 1...", "Estimated time remaining: 12 minutes". After T3 the
     step goes straight to `save_result_completed`: the printer saves the
     offsets itself.
  5. The user closes the page: `EXTRUDER_OFFSET_ACTION_EXIT` →
     `idle`. The plate goes back on by hand.
  To build it in the panel: run steps 1–4 the same way, following
  `calibration_step` (each command answers before its step is done, so
  wait for the `…_done`/`…ed` state, not the reply), with a page per
  manual pause (brush nozzle n, then remove the plate) and a Next button
  that sends the following command. Send `EXTRUDER_OFFSET_ACTION_EXIT` on
  leaving, also after STOP or a failure, and remind the user to put the
  plate back. The printer offers it when `extruder_offset_calibration` and
  `gcode_macro _EXTRUDER_OFFSET_ACTION_PRESTART` exist. Where the offsets
  are saved and what a failed step reports were not seen.
  The panel, as built: an intro with **Start** (the panel doesn't start
  on opening, unlike the U1), then the stages above, each showing its line
  ("Heating toolhead 2…") and overall progress; pauses "Brush nozzle n"
  and "Remove the build plate" with **Next**; a step containing `fail` or
  `error` stops it with the step shown and **Exit**; the close button asks
  "Stop the calibration?" and sends EXIT; at the end "Offsets saved. Put
  the build plate back on." and **OK**, which sends EXIT. Toolheads: as
  many as the printer reports, four if none.
- *Maintenance*: Toolhead Info, Usage Statistics, Filament Feeder ("Use
  only under the guidance of technical support"), Manual Leveling,
  Advanced Mode, Root Access, Toolhead Attach/Detach Coordinate Adjustment,
  Homing Calibration.

**Device Assistant**: a messages inbox. Empty: tray picture and "No new
messages. All systems normal."

### 6.3 What the panel copies first
- **P-M1**: top bar with the toolhead dropdown, home (with the Start card
  showing state and job), Controls with all three tabs, and the
  temperature, fan and top cover pages.
- **P-M2**: Filament with details and the load/unload modes, Start (files),
  the home card during a print, Printing Speed, Device Assistant (from the
  printer's messages).
- **Later or never**: Settings pages that set up the printer itself
  (Account, Wi-Fi, LAN Mode, Language, Terms, Factory Reset, Root Access,
  Advanced Mode, Filament Feeder). These stay on the printer's own screen.
  Print Preferences and calibration only if their Moonraker side turns out
  simple.
- Panel settings of its own (printer address, keep screen on) go behind a
  long press or a small corner entry, so the U1 layout stays as it is.

### 6.4 A shortcut on paxx12
On paxx12 firmware the panel could simply **show the mirror**: the real
screen's picture, with touches sent back. That is pixel-for-pixel the U1
with no copying, but works on paxx12 only. The picture is 480×320 (soft
when scaled to a tablet), at about the speed the PNG can be fetched (the
paxx12 page polls every 100 ms). The mirror's page is GPL-3.0 (paxx12
`screen-apps`), the same licence as this project. It also
copies the U1's hard-to-read look exactly, which P6 rules out, and it
doesn't work on stock firmware or other printers. At most a debugging aid;
the native pages are the plan.

### 6.5 Not on the U1 screen
Extra things (a G-code console, a list of all macros, a camera page) are
left out at first. If added later, they go behind one menu entry so the
U1 pages stay as they are. A camera page, if there is one, is never on the
home screen (P5).

---

## 7. Safety

The panel is mounted at the printer (P4), so the person using it can see
the printer, as with the U1's own screen. It follows the U1 screen's own
rules first (what it allows during a print, what it confirms). On top of
that:
- **Motion only when idle.** During a print only tuning, light, fans,
  pause, resume and cancel are offered. No jogging, homing or extrusion.
- **Confirm** what the U1 screen confirms. Firmware restart and macros
  that are not on the U1 screen are always confirmed.
- **Limits from the printer** (Klipper `max_temp`, `position_max`) where
  reported; clamp inputs to them and leave the final say to the firmware.
- **Emergency stop**: none on the U1's idle pages (§6.2). The panel adds
  one anyway on every page, apart from other buttons and without a
  confirmation (the one deliberate addition to the U1 layout). Whether
  the U1 shows one during a print is still to capture. Afterwards the panel offers a firmware
  restart. On Bambu, the closest equivalent is stop **(verify)**.
- **No commands when the connection is down or stale**: controls grey out
  when status has not arrived for a few seconds.
- Controls are off for a printer until the user turns them on for it (as
  with R7 job controls).

---

## 8. Milestones

| M | Scope | Done when |
|---|---|---|
| P-M0 | **Capture the U1 screen** (§6.1): every page and dialog described in §6, what each control sends on stock and paxx12, screen size. | §6.2 replaced by the real pages; fixtures of the commands in the repo (no screenshots). **Idle pages done 2026-12-19**, and the filament Loading/Unloading pages and commands (§5.1, §6.2). Still open: other commands (extrude/retract, tool change, what ✕ on Loading/Unloading sends, whether Stop asks first, what flow calibration adds to a start). Start done 2026-12-20. Pages during a print done 2026-12-20 (§6.2). |
| P-M1 | `panel` flavor, `ControlCommand` and the new capabilities, Klipper mapping for the U1, the home page and controls page, emergency stop. | Home, jog and heat the U1 from a tablet mounted at it, laid out like the U1 screen. **Built 2026-12-19** (heaters, speed, fans, light, home, jog, motors off, stop and firmware restart; off until turned on in the panel's Settings); tried on the U1 from a phone: readings, homing, jogging, a nozzle target, the light, toolhead 4's fan, motors off, and STOP with the firmware restart work. Toolhead change, extrude and top cover are not in it yet. |
| P-M2 | The rest of the U1 pages: filament per toolhead, tune, print/files, calibration where possible. | Load filament into a U1 toolhead and tune a running print from the panel, the same way as on the U1. **Filament done 2026-12-19**: Filament, Loading Mode and Unloading Mode as on the U1 (tick toolheads, a page that follows the feeder's stages, "pull it out" at the end of an unload) and the filament editor; loaded/empty from the toolhead sensor and feeder state; fits a phone on its side; unload, load and edit tried on the U1 from a phone. **Print page and tuning done 2026-12-20**: opens when a print starts, with Tune, Pause/Resume and Cancel; speed, fans and temperatures during a print; tried on the U1 from a phone. No flow or Z offset, as the U1 offers neither there. **Start done 2026-12-20**: the files as a grid of pictures, Filament Setup with a toolhead per filament, Print Preferences (bed leveling, time-lapse) and Print, sent as the U1's screen sends it; delete from a file's page. Completed and Reprint on a finished print (2026-12-20). **Skip Objects done 2026-12-20**: a numbered map and list, tried on the U1 from a phone. **Calibration started 2026-12-20**: Heated bed leveling and vibration compensation as the U1 runs them, under Settings → Device calibration. Multi-toolhead offset captured (§6.2) and built. **Next**: run all three calibrations from a phone. |
| P-M3 | Polish, receive printers from the phone app, keep-screen-on and mounting, Play listing. | Used next to the U1 for a week. |
| P-M4+ | Other printers on the same pages: other Klipper printers (K2 needs its own capture), then Bambu (§5.2), Prusa with job controls and files only (§5.3). | |

---

## 9. Open questions

1. **Name and listing**: "Printvoyant Panel", or a name of its own?
2. ~~One printer per device or a switcher?~~ One printer per device,
   mounted at it (P4). A way to switch printers can stay in panel settings.
3. **Kiosk use**: is keeping the screen on and Android's own screen pinning
   enough for a mounted tablet, or is a locked-down mode wanted? Should the
   panel dim or blank after a while, as the U1 screen does **(verify)**?
6. **Which tablet or phone**, and how it's mounted and powered: decides
   the screen size to design for (§6.1).
4. **iOS / iPad later?** That decides when to split out a shared package (§3).
5. **Does Printvoyant get some of these controls too** (for example temperatures
   or light), or does it stay at pause, resume and cancel?
