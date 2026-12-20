// Normalised printer status: every driver maps its own protocol to this, so
// the UI never special-cases a brand (spec §3.3).

enum PrinterConnection { connecting, online, offline, authError, error }

enum PrintState {
  idle,
  preparing,
  printing,
  paused,
  finished,
  cancelled,
  error,
  busy,
  unknown,
}

class TempReading {
  const TempReading({
    required this.id,
    required this.label,
    required this.actual,
    this.target,
    this.maxTemp,
  });

  /// Highest target the printer allows, if it says.
  final double? maxTemp;

  /// Stable id from the driver, e.g. `extruder1`, `bed`, `chamber`.
  final String id;
  final String label;
  final double actual;

  /// Null when the sensor has no target (chamber sensors).
  final double? target;

  bool get heating => (target ?? 0) > 0;
}

class FanReading {
  const FanReading({
    required this.id,
    required this.label,
    required this.speed,
    this.settable = false,
    this.toolTempId,
  });

  /// Stable id from the driver, e.g. `fan`, `cavity_fan`.
  final String id;
  final String label;

  /// 0..1
  final double speed;

  /// Whether SetFan works on it (heater fans run on their own).
  final bool settable;

  /// For a toolhead's part-cooling fan: that tool's TempReading.id.
  final String? toolTempId;
}

/// How far a bed leveling has got, as the printer reports it (the U1's
/// bed_mesh.progress).
class BedLevelProgress {
  const BedLevelProgress({
    required this.stage,
    this.point,
    this.points,
    this.preheatLeft,
  });

  /// preheating, prescanning, probing or completed.
  final String stage;
  final int? point;
  final int? points;
  final Duration? preheatLeft;

  bool get running =>
      const {'preheating', 'prescanning', 'probing'}.contains(stage);
}

/// One object of the print, as the slicer labelled it, for skipping it
/// (Klipper's exclude_object).
class PrintObject {
  const PrintObject({
    required this.name,
    this.center,
    this.outline = const [],
    this.skipped = false,
    this.current = false,
  });

  /// The printer's own name for it (what SkipObjects takes).
  final String name;

  /// Bed coordinates in mm.
  final (double, double)? center;
  final List<(double, double)> outline;
  final bool skipped;

  /// Being printed right now.
  final bool current;

  /// "menorah classic" for MENORAH_CLASSIC.STL_ID_0_COPY_0.
  String get label {
    final s = name
        .replaceAll(RegExp(r'_ID_\d+_COPY_\d+$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\.(STL|3MF|OBJ|STEP)$', caseSensitive: false), '')
        .replaceAll('_', ' ')
        .trim()
        .toLowerCase();
    return s.isEmpty ? name : s;
  }
}

/// A top cover with its own two fans (the Snapmaker U1's accessory).
class TopCover {
  const TopCover({
    required this.exhaust,
    required this.recirculation,
    this.mode,
  });
  final FanReading exhaust;
  final FanReading recirculation;

  /// What the printer's screen calls its mode ("External circulation"), if
  /// known.
  final String? mode;

  bool get on => exhaust.speed > 0 || recirculation.speed > 0;
}

class FilamentInfo {
  const FilamentInfo({this.type, this.colorArgb, this.name, this.vendor});
  final String? type;

  /// Brand, where the printer keeps one ("Generic", "Snapmaker").
  final String? vendor;

  /// 0xAARRGGBB, or null if unknown.
  final int? colorArgb;
  final String? name;
}

class ToolInfo {
  const ToolInfo({
    required this.index,
    required this.active,
    this.filament,
    this.loaded,
    this.label,
    this.tempId,
    this.feedState,
  });

  /// 0-based; shown to users as index + 1, like on the printers.
  final int index;

  /// Shown instead of "T1" when set ("Slot 1", "Ext", "Nozzle").
  final String? label;

  /// The TempReading.id of this tool's nozzle, if it has its own.
  final String? tempId;

  String get displayLabel => label ?? 'T${index + 1}';
  final bool active;
  final FilamentInfo? filament;

  /// Whether filament is loaded, if the printer says.
  final bool? loaded;

  /// What the printer's filament feeder is doing for this tool, in its own
  /// words, where it says (Snapmaker U1 `channel_state`: `load_heating`,
  /// `unload_doing`, `unload_finish`, `wait_insert` …). See [FeedStage].
  final String? feedState;

  FeedStage? get feedStage => FeedStage.of(feedState);
}

/// A feeder state, sorted into what the panel shows.
enum FeedStage {
  loading,
  loaded,
  loadFailed,
  unloading,
  unloaded,
  waitingForFilament;

  static FeedStage? of(String? s) {
    if (s == null) return null;
    if (s == 'load_finish') return loaded;
    if (s == 'unload_finish') return unloaded;
    if (s == 'wait_insert' || s == 'preload_finish') return waitingForFilament;
    if (s.endsWith('_fail')) return loadFailed;
    if (s.startsWith('unload_')) return unloading;
    if (s.startsWith('load_') || s.startsWith('preload_')) return loading;
    return null;
  }
}

class JobInfo {
  const JobInfo({
    required this.fileName,
    this.filePath,
    this.toolMap,
    this.progress,
    this.elapsed,
    this.remaining,
    this.currentLayer,
    this.totalLayers,
    this.thumbnailUrl,
  });

  final String fileName;

  /// The printer's own path (PrintFile.path), where it says.
  final String? filePath;

  /// The file's tool → the printer's tool it printed with, where the printer
  /// says (the U1), so Reprint can use the same toolheads.
  final Map<int, int>? toolMap;

  /// 0..1
  final double? progress;
  final Duration? elapsed;
  final Duration? remaining;
  final int? currentLayer;
  final int? totalLayers;
  final Uri? thumbnailUrl;

  DateTime? etaFrom(DateTime now) =>
      remaining == null ? null : now.add(remaining!);
}

class PrinterStatus {
  const PrinterStatus({
    required this.connection,
    this.state = PrintState.unknown,
    this.job,
    this.temps = const [],
    this.tools = const [],
    this.lightOn,
    this.message,
    this.updatedAt,
    this.fans = const [],
    this.speedFactor,
    this.homedAxes,
    this.position,
    this.axisMin,
    this.axisMax,
    this.topCover,
    this.objects = const [],
    this.bedLevel,
    this.offsetStep,
  });

  const PrinterStatus.connecting()
    : this(connection: PrinterConnection.connecting);

  final PrinterConnection connection;
  final PrintState state;
  final JobInfo? job;
  final List<TempReading> temps;
  final List<ToolInfo> tools;
  final bool? lightOn;

  /// The printer's own status or error text.
  final String? message;
  final DateTime? updatedAt;

  final List<FanReading> fans;

  /// Speed override, 1.0 = 100 %.
  final double? speedFactor;

  /// Homed axes as letters ("xyz", "" for none); null if not reported.
  final String? homedAxes;

  /// Toolhead position [x, y, z] and the travel limits, if reported
  /// (the panel asks for them, see MoonrakerSession.reportMotion).
  final List<double>? position;
  final List<double>? axisMin;
  final List<double>? axisMax;

  /// Null when there is none, or the printer doesn't say.
  final TopCover? topCover;

  /// The print's labelled objects, in the file's order; empty when the
  /// file has none or the printer doesn't say.
  final List<PrintObject> objects;

  /// The last bed leveling, where the printer says.
  final BedLevelProgress? bedLevel;

  /// The U1's multi-toolhead offset calibration step
  /// (`extruder_offset_calibration.calibration_step`, e.g. `idle`,
  /// `extruder1_heated`), where the printer reports one.
  final String? offsetStep;

  bool get isOnline => connection == PrinterConnection.online;
  bool get hasActiveJob =>
      state == PrintState.preparing ||
      state == PrintState.printing ||
      state == PrintState.paused;

  PrinterStatus copyWith({PrinterConnection? connection, String? message}) =>
      PrinterStatus(
        connection: connection ?? this.connection,
        state: state,
        job: job,
        temps: temps,
        tools: tools,
        lightOn: lightOn,
        message: message ?? this.message,
        updatedAt: updatedAt,
        fans: fans,
        speedFactor: speedFactor,
        homedAxes: homedAxes,
        position: position,
        axisMin: axisMin,
        axisMax: axisMax,
        topCover: topCover,
        objects: objects,
        bedLevel: bedLevel,
        offsetStep: offsetStep,
      );
}
