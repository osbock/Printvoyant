// Bambu `print` reports -> PrinterStatus. Pure Dart; tested with fixtures.
// Field meanings: docs/spikes/m0-bambu-a1-mini.md.

import '../../../core/colors.dart';
import '../../../core/printer_status.dart';

class BambuState {
  /// Merged `print` object from push_status messages.
  final Map<String, Object?> print = {};

  /// Product name from get_version, e.g. "Bambu Lab A1 mini".
  String? model;

  /// Merges a full report or a delta. Maps one level down (e.g. `ams`) are
  /// merged key by key; lists are replaced.
  void merge(Map<String, Object?> delta) {
    delta.forEach((k, v) {
      final old = print[k];
      if (v is Map && old is Map) {
        print[k] = {...old.cast<String, Object?>(), ...v.cast<String, Object?>()};
      } else {
        print[k] = v;
      }
    });
  }

  /// Reads the product name out of a get_version `info` message.
  void readVersion(Map<String, Object?> info) {
    for (final m in (info['module'] as List? ?? const []).whereType<Map>()) {
      final name = m['product_name'];
      if (name is String && name.isNotEmpty) {
        model = name;
        return;
      }
    }
  }

  bool get hasReport => print.containsKey('gcode_state');

  /// An AMS (or AMS lite) is attached.
  bool get hasAms => ((print['ams'] as Map?)?['ams'] as List?)?.isNotEmpty ?? false;

  /// A1, A1 mini, P1P and P1S have no chamber sensor; they report a dummy.
  bool get hasChamberSensor {
    final m = (model ?? '').toUpperCase();
    return m.contains('X1') || m.contains('H2');
  }

  /// A1/P1 use the port-6000 JPEG camera; X1/H2 use RTSPS on 322.
  bool get usesJpegCamera {
    final m = (model ?? '').toUpperCase();
    return m.contains('A1') || m.contains('P1');
  }

  PrinterStatus toStatus({PrinterConnection connection = PrinterConnection.online, DateTime? now}) {
    if (!hasReport) return PrinterStatus(connection: connection);
    final state = _state();
    return PrinterStatus(
      connection: connection,
      state: state,
      job: _job(state),
      temps: _temps(),
      tools: _tools(),
      message: _message(),
      updatedAt: now ?? DateTime.now(),
    );
  }

  PrintState _state() {
    final layer = _int(print['layer_num']);
    return switch (print['gcode_state']) {
      'IDLE' => PrintState.idle,
      'PREPARE' || 'SLICING' => PrintState.preparing,
      'RUNNING' => (layer ?? 1) == 0 ? PrintState.preparing : PrintState.printing,
      'PAUSE' => PrintState.paused,
      'FINISH' => PrintState.finished,
      'FAILED' => _realError ? PrintState.error : PrintState.cancelled,
      _ => PrintState.unknown,
    };
  }

  JobInfo? _job(PrintState state) {
    final name = (print['subtask_name'] as String?)?.trim();
    if (state == PrintState.idle || name == null || name.isEmpty) return null;
    final percent = _num(print['mc_percent']);
    final minutes = _num(print['mc_remaining_time']);
    final total = _int(print['total_layer_num']);
    return JobInfo(
      fileName: name,
      progress: state == PrintState.finished ? 1.0 : (percent == null ? null : percent / 100),
      remaining: state == PrintState.finished
          ? Duration.zero
          : minutes == null
              ? null
              : Duration(seconds: (minutes * 60).round()),
      currentLayer: _int(print['layer_num']),
      totalLayers: total == 0 ? null : total,
    );
  }

  List<TempReading> _temps() => [
        if (_num(print['nozzle_temper']) != null)
          TempReading(
              id: 'nozzle',
              label: 'Nozzle',
              actual: _num(print['nozzle_temper'])!,
              target: _num(print['nozzle_target_temper'])),
        if (_num(print['bed_temper']) != null)
          TempReading(
              id: 'bed',
              label: 'Bed',
              actual: _num(print['bed_temper'])!,
              target: _num(print['bed_target_temper'])),
        if (_chamber() != null) TempReading(id: 'chamber', label: 'Chamber', actual: _chamber()!),
      ];

  /// Newer X1/H2 firmware reports the chamber under `device.ctc.info.temp`
  /// and drops `chamber_temper`; A1/P1 send a dummy `chamber_temper` (5).
  double? _chamber() {
    final device = print['device'];
    if (device is Map) {
      final ctc = device['ctc'];
      if (ctc is Map && ctc['info'] is Map) {
        final t = _num((ctc['info'] as Map)['temp']);
        if (t != null) return t;
      }
    }
    return hasChamberSensor ? _num(print['chamber_temper']) : null;
  }

  /// AMS slots (numbered from 1 as on the printer) and the external spool.
  List<ToolInfo> _tools() {
    final ams = print['ams'] is Map ? print['ams'] as Map : const {};
    final trayNow = int.tryParse('${ams['tray_now'] ?? ''}');
    final out = <ToolInfo>[];
    for (final unit in (ams['ams'] as List? ?? const []).whereType<Map>()) {
      final unitId = int.tryParse('${unit['id']}') ?? 0;
      for (final tray in (unit['tray'] as List? ?? const []).whereType<Map>()) {
        final slot = unitId * 4 + (int.tryParse('${tray['id']}') ?? 0);
        out.add(_tray(tray, slot, 'Slot ${slot + 1}', trayNow == slot));
      }
    }
    final vt = print['vt_tray'];
    if (vt is Map) out.add(_tray(vt, out.length, 'Ext', trayNow == 254));
    return out;
  }

  ToolInfo _tray(Map tray, int index, String label, bool active) {
    final type = (tray['tray_type'] as String?)?.trim() ?? '';
    final loaded = type.isNotEmpty;
    return ToolInfo(
      index: index,
      label: label,
      active: active,
      loaded: loaded,
      filament: loaded
          ? FilamentInfo(
              type: type,
              name: (tray['tray_sub_brands'] as String?)?.trim().isEmpty ?? true
                  ? null
                  : tray['tray_sub_brands'] as String,
              colorArgb: rgbaToArgb(tray['tray_color'] as String?))
          : null,
    );
  }

  /// Codes the printer sets when a print is cancelled (from the app, the
  /// screen or the slicer): a normal stop, not an error.
  static const _cancelCodes = {0x0300400C, 0x0500400E};

  int get _error => _int(print['print_error']) ?? 0;
  bool get _realError => _error != 0 && !_cancelCodes.contains(_error);

  String? _message() {
    final err = _error;
    if (_cancelCodes.contains(err)) return 'Print cancelled';
    if (err != 0) return 'Printer error ${err.toRadixString(16).toUpperCase().padLeft(8, '0')} (see the printer screen)';
    final hms = print['hms'];
    if (hms is List && hms.isNotEmpty) {
      return '${hms.length} printer notice${hms.length > 1 ? 's' : ''} (HMS); see the printer screen';
    }
    return null;
  }
}

double? _num(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
int? _int(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
