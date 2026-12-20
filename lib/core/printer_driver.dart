import 'config_schema.dart';
import 'models.dart';
import 'print_files.dart';
import 'printer_control.dart';
import 'printer_status.dart';

/// What a printer type can do; the UI shows or hides things from this.
enum Capability {
  pause,
  resume,
  cancel,
  light,
  multiTool,
  filamentColors,
  thumbnails,
  layerInfo,
  chamberTemp,
  builtInCamera,

  /// Lists the print files stored on the printer.
  files,

  /// Starts a print from a stored file.
  startPrint,

  /// Deletes stored files.
  deleteFiles,

  /// Starts a print with StartOptions: a toolhead per filament, bed
  /// leveling, time-lapse (Snapmaker U1).
  printOptions,

  // Panel controls (PANEL_SPEC §4.1), sent with PrinterSession.control.

  /// Home all axes, or X/Y/Z separately.
  home,

  /// Relative moves on X/Y/Z.
  jog,

  /// Heater targets (nozzles, bed, chamber).
  setTemps,

  /// Fans the printer lets us set (PrinterStatus.fans, settable ones).
  fans,

  /// Speed override.
  speedFactor,

  /// Turn the steppers off.
  motorsOff,

  /// Clear a finished job (ClearJob).
  clearJob,

  /// Skip objects of the running print (SkipObjects).
  skipObjects,

  /// Heated bed leveling (LevelBed), Snapmaker U1.
  levelBed,

  /// Vibration compensation (CalibrateVibration), Snapmaker U1.
  calibrateVibration,

  /// Multi-toolhead offset calibration (OffsetCalibration), Snapmaker U1.
  calibrateOffsets,

  /// Stop at once.
  emergencyStop,

  /// Firmware restart after an emergency stop or error.
  restart,

  /// Load and unload filament per toolhead.
  filamentLoadUnload,

  /// Set a toolhead's filament type and colour.
  filamentEdit,
}

/// Job controls (R7). Only offered when the printer has a job and the user
/// turned controls on for that printer.
enum JobCommand { pause, resume, cancel }

/// A printer type compiled into the app ("class" in the spec, §3.1).
abstract class PrinterDriver {
  String get id;
  String get displayName;

  /// Settings the add/edit form asks for.
  List<ConfigField> get configSchema;

  /// What this type can do in general. A connected session may know more
  /// (e.g. multi-tool only on some Klipper printers).
  Set<Capability> get capabilities;

  /// Settings the driver fills in itself on first connect (a serial number,
  /// a certificate pin). The add form runs a connection test before saving
  /// when any of these are missing.
  List<String> get learnedKeys => const [];

  PrinterSession connect(PrinterConfig config);
}

/// One live connection to one printer.
abstract class PrinterSession {
  /// Normalised status; emits on every meaningful change (throttled).
  Stream<PrinterStatus> get status;

  /// The latest status, for widgets that open mid-stream.
  PrinterStatus get current;

  /// Cameras the printer itself reports. Empty if none.
  Future<List<CameraConfig>> discoverCameras();

  /// Capabilities found on this particular printer.
  Set<Capability> get capabilities;

  /// Settings learned while connecting (see PrinterDriver.learnedKeys).
  Map<String, Object?> get learnedSettings => const {};

  /// Headers needed to load the printer's images (thumbnails).
  Map<String, String> get imageHeaders => const {};

  /// Sends a job command. Completes once the printer accepted it (or, for
  /// printers that don't answer commands, once it was sent); throws with a
  /// message for the user if it could not be sent or was refused.
  Future<void> send(JobCommand command);

  /// Sends a panel control (PANEL_SPEC §4.2). Completes once the printer
  /// accepted it; throws [ControlRejected] (or another error with a message
  /// for the user) if it was refused. Only called for capabilities the
  /// session reports.
  Future<void> control(ControlCommand command);

  /// Files and folders in [folder] ('' for the top), newest first, folders
  /// first. Throws with a message for the user on failure.
  Future<List<PrintFile>> listFiles([String folder = '']);

  /// [file] with what can only be learned by reading it (Bambu: image,
  /// time, filaments). Printers whose listing has everything return it as
  /// it is.
  Future<PrintFile> fileDetails(PrintFile file);

  /// Starts printing [file]. Completes once the printer accepted it.
  /// [options] count only where the session has [Capability.printOptions].
  Future<void> startPrint(PrintFile file, {StartOptions? options});

  /// Deletes [file] (not a folder) from the printer. Completes once it is
  /// gone; throws with a message for the user if the printer refused.
  Future<void> deleteFile(PrintFile file);

  Future<void> dispose();
}
