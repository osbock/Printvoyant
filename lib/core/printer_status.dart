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
  });

  /// Stable id from the driver, e.g. `extruder1`, `bed`, `chamber`.
  final String id;
  final String label;
  final double actual;

  /// Null when the sensor has no target (chamber sensors).
  final double? target;

  bool get heating => (target ?? 0) > 0;
}

class FilamentInfo {
  const FilamentInfo({this.type, this.colorArgb, this.name});
  final String? type;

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
}

class JobInfo {
  const JobInfo({
    required this.fileName,
    this.progress,
    this.elapsed,
    this.remaining,
    this.currentLayer,
    this.totalLayers,
    this.thumbnailUrl,
  });

  final String fileName;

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
  });

  const PrinterStatus.connecting() : this(connection: PrinterConnection.connecting);

  final PrinterConnection connection;
  final PrintState state;
  final JobInfo? job;
  final List<TempReading> temps;
  final List<ToolInfo> tools;
  final bool? lightOn;

  /// The printer's own status or error text.
  final String? message;
  final DateTime? updatedAt;

  bool get isOnline => connection == PrinterConnection.online;
  bool get hasActiveJob =>
      state == PrintState.preparing ||
      state == PrintState.printing ||
      state == PrintState.paused;

  PrinterStatus copyWith({
    PrinterConnection? connection,
    String? message,
  }) =>
      PrinterStatus(
        connection: connection ?? this.connection,
        state: state,
        job: job,
        temps: temps,
        tools: tools,
        lightOn: lightOn,
        message: message ?? this.message,
        updatedAt: updatedAt,
      );
}
