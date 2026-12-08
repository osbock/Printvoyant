// PrusaLink responses -> PrinterStatus. Pure Dart; tested with fixtures.
// Field meanings: docs/spikes/m0-prusa-mk3-9s.md.

import '../../../core/printer_status.dart';

class PrusaLinkState {
  /// `/api/v1/status` body.
  Map<String, Object?> status = const {};

  /// `/api/v1/job` body, or null when there is no job (HTTP 204).
  Map<String, Object?>? job;

  /// Filament type from the legacy `/api/printer` telemetry.
  String? material;

  bool get hasStatus => status['printer'] is Map;

  Map<String, Object?> get _printer =>
      status['printer'] is Map ? (status['printer'] as Map).cast<String, Object?>() : const {};

  PrinterStatus toStatus({
    required Uri base,
    PrinterConnection connection = PrinterConnection.online,
    DateTime? now,
  }) {
    final p = _printer;
    final raw = (p['state'] as String? ?? '').toUpperCase();
    final state = switch (raw) {
      'IDLE' || 'READY' => PrintState.idle,
      'BUSY' => PrintState.busy,
      'PRINTING' => PrintState.printing,
      'PAUSED' || 'ATTENTION' => PrintState.paused,
      'FINISHED' => PrintState.finished,
      'STOPPED' => PrintState.cancelled,
      'ERROR' => PrintState.error,
      _ => PrintState.unknown,
    };
    return PrinterStatus(
      connection: connection,
      state: state,
      job: _job(state, base),
      temps: [
        if (p['temp_nozzle'] is num)
          TempReading(
              id: 'nozzle',
              label: 'Nozzle',
              actual: (p['temp_nozzle'] as num).toDouble(),
              target: (p['target_nozzle'] as num?)?.toDouble()),
        if (p['temp_bed'] is num)
          TempReading(
              id: 'bed',
              label: 'Bed',
              actual: (p['temp_bed'] as num).toDouble(),
              target: (p['target_bed'] as num?)?.toDouble()),
      ],
      tools: [
        if (material != null && material!.isNotEmpty && material != '---')
          ToolInfo(
            index: 0,
            active: true,
            label: 'Nozzle',
            tempId: 'nozzle',
            loaded: true,
            filament: FilamentInfo(type: material),
          ),
      ],
      message: raw == 'ATTENTION' ? 'The printer needs attention (see its screen)' : null,
      updatedAt: now ?? DateTime.now(),
    );
  }

  JobInfo? _job(PrintState state, Uri base) {
    if (state == PrintState.idle) return null;
    final j = job;
    final sj = status['job'] is Map ? (status['job'] as Map) : null;
    if (j == null && sj == null) return null;
    final file = j?['file'] is Map ? (j!['file'] as Map) : const {};
    final name = (file['display_name'] ?? file['name'] ?? 'Print job') as String;
    final progress = ((j?['progress'] ?? sj?['progress']) as num?)?.toDouble();
    final remaining = ((j?['time_remaining'] ?? sj?['time_remaining']) as num?)?.toInt();
    final printing = ((j?['time_printing'] ?? sj?['time_printing']) as num?)?.toInt();
    final refs = file['refs'] is Map ? file['refs'] as Map : const {};
    final thumb = refs['thumbnail'] as String?;
    return JobInfo(
      fileName: name,
      progress: state == PrintState.finished ? 1.0 : (progress == null ? null : progress / 100),
      remaining: state == PrintState.finished
          ? Duration.zero
          : remaining == null || remaining < 0
              ? null
              : Duration(seconds: remaining),
      elapsed: printing == null ? null : Duration(seconds: printing),
      thumbnailUrl: thumb == null ? null : base.resolve(thumb),
    );
  }
}
