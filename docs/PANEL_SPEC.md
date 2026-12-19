# Printvoyant Panel: Product & Technical Spec

Status: **Draft v0.1** (2026-12-19): idea and requirements gathering, nothing built yet.
Owner: Kevin
Working name: **Printvoyant Panel** (may change).

An Android app that does most of what a printer's own touchscreen does,
over the local network, so a phone or tablet mounted on or right next to
the printer can serve as an extra control panel. To start with it is
modelled on the **Snapmaker U1** front panel and looks as much like it as
possible (P3). It shares the printer drivers and status model with
Printvoyant ([SPEC.md](SPEC.md)) and is built from the same repository as
its own flavor and store listing, like the TV app (SPEC.md §6.5).

Printvoyant itself stays **monitoring first**: full control remains a
non-goal there (SPEC.md §1). Full control is the goal here.

---

## 1. Goals and non-goals

### Goals
- **Look and work like the U1's own screen** (P3): the same screens, layout,
  order of controls, flows and confirmations, so someone who knows the U1
  panel needs nothing new to learn. Where the U1 screen and this spec's
  general ideas disagree, the U1 screen wins.
- Control a printer from a phone or tablet the way its touchscreen does:
  home, jog, temperatures, fans, speed and flow, Z offset, extrude and
  retract, load and unload filament, light, macros, emergency stop.
- **Mounted at the printer** (P4): one printer per device, opened at start,
  screen kept on. The person using it can see the printer, so the main
  screen has **no camera view** (P5).
- Work on the LAN with no cloud, like Printvoyant (Tailscale counts as LAN, R6).
- A tablet or phone in the U1 screen's orientation, scaled up from it
  **(verify the U1 screen's size and aspect)**.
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
`flutter run --flavor panel`, app ID `io.github.osbock.printvoyant.panel`
(verify the name is free on Play). If the panel later needs iOS/macOS, or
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
- **Creality K2**: CFS filament probably in `box` (SPEC.md §4.1.2), and
  load/unload possibly through Creality macros or a separate service
  **(verify)**. Old Moonraker (API 1.0.5): check that everything above exists.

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

The screens **follow the U1 front panel** (P3): the same home screen, the
same pages reached the same way, controls in the same places and order,
the same wording where it reads well in English, and the same
confirmations. This section is filled in from the real screen in P-M0
(§8). Nothing below is meant to override what the U1 does.

### 6.1 Capturing the U1 screen (P-M0)
- **Screenshots of every page and dialog**: the paxx12 firmware mirrors the
  touchscreen at `/screen/` (SPEC.md §4.1.1), so pages can be captured from
  a computer; on stock firmware, photos of the screen. Kept locally for
  reference only: **not committed** (they contain Snapmaker's artwork, §1).
  The spec gets a written description of each page instead: what is on it,
  where, and what each control does.
- **What each control sends**: watch Moonraker while pressing each button
  on the U1 screen (Moonraker's G-code store and `notify_gcode_response`,
  or the WebSocket traffic), on stock and paxx12 firmware. This shows which
  Snapmaker macros and objects the panel must use to do the same thing
  (for example toolhead and filament actions).
- **Screen size and aspect**, so the layout scales to tablets and phones
  without moving things around.

### 6.2 Pages (to be replaced by the capture)
Expected from the capabilities in §4, **(verify)** every one against the
U1:
1. **Home**: printer state, job and progress, temperatures of the four
   toolheads, bed and chamber, loaded filament per toolhead (shared with
   Printvoyant's R8 display), and the entries to the other pages. No camera
   (P5).
2. **Print / files**: files on the printer and starting one (SPEC.md §6.3);
   pause, resume and cancel during a print.
3. **Controls**: home, jog with step choice, motors off; temperatures;
   extrude and retract; fans; light.
4. **Filament**: load and unload per toolhead, as the U1 screen does it.
5. **Tune** during a print: speed, flow, Z offset, fans.
6. **Calibration and maintenance** pages the U1 has, where they are run by
   macros the panel can call **(verify)**.
7. **Settings** of the U1 screen that map to something on the printer.
   Panel settings of its own (printer address, receive printers from the
   phone app, keep the screen on) are kept apart so they don't change the
   U1's layout.

### 6.3 Not on the U1 screen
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
- **Emergency stop** where the U1 screen has it; if the U1 has none on its
  main pages, one anyway on every page, apart from other buttons, without
  a confirmation **(verify the U1's)**. Afterwards the panel offers a firmware
  restart. On Bambu, the closest equivalent is stop **(verify)**.
- **No commands when the connection is down or stale**: controls grey out
  when status has not arrived for a few seconds.
- Controls are off for a printer until the user turns them on for it (as
  with R7 job controls).

---

## 8. Milestones

| M | Scope | Done when |
|---|---|---|
| P-M0 | **Capture the U1 screen** (§6.1): every page and dialog described in §6, what each control sends on stock and paxx12, screen size. | §6.2 replaced by the real pages; fixtures of the commands in the repo (no screenshots). |
| P-M1 | `panel` flavor, `ControlCommand` and the new capabilities, Klipper mapping for the U1, the home page and controls page, emergency stop. | Home, jog and heat the U1 from a tablet mounted at it, laid out like the U1 screen. |
| P-M2 | The rest of the U1 pages: filament per toolhead, tune, print/files, calibration where possible. | Load filament into a U1 toolhead and tune a running print from the panel, the same way as on the U1. |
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
