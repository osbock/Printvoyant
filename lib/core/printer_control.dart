// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// Printer controls beyond pause / resume / cancel (PANEL_SPEC §4.2). One
/// typed command per control, which each driver maps to its protocol.
library;

/// An axis to home or move.
enum MotionAxis { x, y, z }

sealed class ControlCommand {
  const ControlCommand();
}

/// Home [axes]; all of them when empty.
class Home extends ControlCommand {
  const Home([this.axes = const {}]);
  final Set<MotionAxis> axes;
}

/// Move [axis] by [mm] relative to where it is.
class Jog extends ControlCommand {
  const Jog(this.axis, this.mm);
  final MotionAxis axis;
  final double mm;
}

/// Set a heater's target; 0 turns it off. [heaterId] is a TempReading.id.
class SetTarget extends ControlCommand {
  const SetTarget(this.heaterId, this.celsius);
  final String heaterId;
  final double celsius;
}

/// Set a fan's speed, 0..1. [fanId] is a FanReading.id.
class SetFan extends ControlCommand {
  const SetFan(this.fanId, this.speed);
  final String fanId;
  final double speed;
}

/// Speed override, 1.0 = 100 %.
class SetSpeedFactor extends ControlCommand {
  const SetSpeedFactor(this.factor);
  final double factor;
}

class SetLight extends ControlCommand {
  const SetLight(this.on);
  final bool on;
}

/// One step of the U1's multi-toolhead offset calibration
/// (`EXTRUDER_OFFSET_ACTION_*`, PANEL_SPEC §6.2). Each answers at once; the
/// printer reports the step done in `PrinterStatus.offsetStep`. [tool] is
/// 0–3 where the action takes one.
class OffsetCalibration extends ControlCommand {
  const OffsetCalibration(this.action, [this.tool = 0]);
  final OffsetAction action;
  final int tool;
}

enum OffsetAction {
  prestart,
  heat,
  autoClean,
  manualClean,
  waitCool,
  detectPlate,
  probe,
  exit,
}

/// Heated bed leveling as the U1's Device Calibration runs it: heat the
/// bed, home, check the plate, clean the nozzle, probe the bed, heaters off.
class LevelBed extends ControlCommand {
  const LevelBed();
}

/// Vibration compensation as the U1's Device Calibration runs it: fans off,
/// home, then the printer's SHAPER_CALIBRATE, which keeps the result.
class CalibrateVibration extends ControlCommand {
  const CalibrateVibration();
}

/// Stops printing the named objects (PrintObject.name) for the rest of
/// the print.
class SkipObjects extends ControlCommand {
  const SkipObjects(this.names);
  final List<String> names;
}

/// Clears a finished job, so the printer shows idle again (the U1's
/// Completed button).
class ClearJob extends ControlCommand {
  const ClearJob();
}

class MotorsOff extends ControlCommand {
  const MotorsOff();
}

/// Stops the printer at once. Klipper then needs a firmware restart.
class EmergencyStop extends ControlCommand {
  const EmergencyStop();
}

class FirmwareRestart extends ControlCommand {
  const FirmwareRestart();
}

/// The printer (or the app, before sending) refused a command. [message]
/// is shown to the user as it is.
class ControlRejected implements Exception {
  const ControlRejected(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Load filament into toolhead [tool] (0-based) from its feeder.
class LoadFilament extends ControlCommand {
  const LoadFilament(this.tool);
  final int tool;
}

/// Heat toolhead [tool] (0-based) and pull its filament out.
class UnloadFilament extends ControlCommand {
  const UnloadFilament(this.tool);
  final int tool;
}

/// Say what filament is in toolhead [tool] (0-based), as the printer's own
/// filament editor does.
class SetFilament extends ControlCommand {
  const SetFilament(
    this.tool, {
    required this.type,
    this.subtype = '',
    this.vendor = 'Generic',
    required this.colorArgb,
  });
  final int tool;
  final String type;
  final String subtype;
  final String vendor;

  /// 0xAARRGGBB
  final int colorArgb;
}
