import 'config_schema.dart';
import 'models.dart';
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
}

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

  Future<void> dispose();
}
