// Turns Moonraker's printer objects into a PrinterStatus. Pure Dart, no I/O,
// so it is tested against recorded fixtures. Field meanings and the U1
// quirks are in docs/spikes/m0-u1-moonraker.md.

import '../../../core/colors.dart';
import '../../../core/models.dart';

export '../../../core/colors.dart' show rgbaToArgb;
import '../../../core/printer_status.dart';

/// Objects to subscribe to, filtered against what the printer has.
/// `idle_timeout` is left out on purpose: it ticks ~4x/s while printing.
bool wantedObject(String name) {
  const exact = {
    'print_stats',
    'virtual_sdcard',
    'display_status',
    'webhooks',
    'toolhead',
    'heater_bed',
    'pause_resume',
    'print_task_config',
    'machine_state_manager',
  };
  if (exact.contains(name)) return true;
  if (RegExp(r'^extruder\d*$').hasMatch(name)) return true;
  return name.startsWith('temperature_sensor ') ||
      name.startsWith('heater_generic ');
}

/// Field lists for the subscription (null = all fields).
Map<String, List<String>?> subscriptionFor(Iterable<String> available) => {
      for (final o in available.where(wantedObject))
        o: switch (o) {
          'toolhead' => ['extruder'],
          'virtual_sdcard' => ['progress', 'is_active', 'file_path'],
          'print_task_config' => [
              'filament_exist',
              'filament_type',
              'filament_sub_type',
              'filament_color_rgba',
            ],
          _ when o.startsWith('extruder') => ['temperature', 'target'],
          _ => null,
        },
    };

class MoonrakerState {
  /// Merged printer objects: name -> fields.
  final Map<String, Map<String, Object?>> objects = {};

  /// `server/files/metadata` result for the current file, if fetched.
  Map<String, Object?>? fileMetadata;
  String? metadataFor;

  /// Merges a full query result or a `notify_status_update` delta.
  void merge(Map<String, Object?> status) {
    status.forEach((name, fields) {
      if (fields is! Map) return;
      final target = objects.putIfAbsent(name, () => {});
      fields.forEach((k, v) => target[k as String] = v);
    });
  }

  Map<String, Object?> obj(String name) => objects[name] ?? const {};

  String? get fileName {
    final f = obj('print_stats')['filename'];
    return f is String && f.isNotEmpty ? f : null;
  }

  PrinterStatus toStatus({
    required Uri apiBase,
    PrinterConnection connection = PrinterConnection.online,
    DateTime? now,
  }) {
    final temps = _temps();
    final tools = _tools();
    final (state, message) = _state();
    return PrinterStatus(
      connection: connection,
      state: state,
      job: _job(state, apiBase),
      temps: temps,
      tools: tools,
      message: message,
      updatedAt: now ?? DateTime.now(),
    );
  }

  (PrintState, String?) _state() {
    final hooks = obj('webhooks');
    final klippy = hooks['state'] as String?;
    if (klippy != null && klippy != 'ready') {
      final msg = hooks['state_message'] as String?;
      return switch (klippy) {
        'startup' => (PrintState.busy, msg),
        _ => (PrintState.error, msg),
      };
    }
    final ps = obj('print_stats');
    final msg = (ps['message'] as String?)?.trim();
    final message = msg == null || msg.isEmpty ? null : msg;
    final state = switch (ps['state']) {
      'standby' => PrintState.idle,
      'printing' => _preparing() ? PrintState.preparing : PrintState.printing,
      'paused' => PrintState.paused,
      'complete' => PrintState.finished,
      'cancelled' => PrintState.cancelled,
      'error' => PrintState.error,
      _ => PrintState.unknown,
    };
    return (state, message);
  }

  /// The U1 says "printing" for ~5 min of heating and calibration before
  /// layer 1. Layer 0 (when the slicer reports layers) or a non-zero
  /// Snapmaker action code means it hasn't started printing yet.
  /// Without layer info, Klipper's print_duration (which only counts once
  /// the print itself runs) still being 0 means the same.
  bool _preparing() {
    final ps = obj('print_stats');
    final info = ps['info'];
    final layer = info is Map ? info['current_layer'] : null;
    if (layer is num) return layer == 0;
    final action = obj('machine_state_manager')['action_code'];
    if (action is num && action != 0) return true;
    final printed = ps['print_duration'];
    return printed is num && printed == 0;
  }

  JobInfo? _job(PrintState state, Uri apiBase) {
    final name = fileName;
    if (name == null || state == PrintState.idle) return null;
    final ps = obj('print_stats');
    final info = ps['info'] is Map ? ps['info'] as Map : const {};
    final progress = _num(obj('virtual_sdcard')['progress']) ??
        _num(obj('display_status')['progress']);
    final printSecs = _num(ps['print_duration']);
    final meta = metadataFor == name ? fileMetadata : null;
    final estimate = _num(meta?['estimated_time']);

    Duration? remaining;
    if (state == PrintState.finished) {
      remaining = Duration.zero;
    } else if (state == PrintState.preparing) {
      remaining = estimate == null ? null : _secs(estimate);
    } else if (estimate != null && estimate > 0 && printSecs != null) {
      // Slicer estimate minus time actually printed, as Mainsail does.
      remaining = _secs((estimate - printSecs).clamp(0, double.infinity));
    } else if (progress != null && progress > 0.01 && printSecs != null) {
      remaining = _secs(printSecs / progress - printSecs);
    }

    return JobInfo(
      fileName: name.split('/').last,
      progress: state == PrintState.finished ? 1.0 : progress,
      elapsed: printSecs == null ? null : _secs(printSecs),
      remaining: remaining,
      currentLayer: _int(info['current_layer']),
      totalLayers: _int(info['total_layer']) ?? _int(meta?['layer_count']),
      thumbnailUrl: _thumbnail(name, meta, apiBase),
    );
  }

  Uri? _thumbnail(String file, Map<String, Object?>? meta, Uri apiBase) {
    final thumbs = meta?['thumbnails'];
    if (thumbs is! List || thumbs.isEmpty) return null;
    final best = thumbs.whereType<Map>().reduce(
        (a, b) => (_num(a['width']) ?? 0) >= (_num(b['width']) ?? 0) ? a : b);
    final rel = best['relative_path'] as String?;
    if (rel == null) return null;
    final dir = file.contains('/') ? file.substring(0, file.lastIndexOf('/') + 1) : '';
    final segs = ['server', 'files', 'gcodes', ...'$dir$rel'.split('/')];
    return apiBase.replace(pathSegments: segs.where((s) => s.isNotEmpty));
  }

  List<String> get _extruders {
    final names = objects.keys
        .where((k) => RegExp(r'^extruder\d*$').hasMatch(k))
        .toList()
      ..sort((a, b) => _extruderIndex(a).compareTo(_extruderIndex(b)));
    return names;
  }

  List<TempReading> _temps() {
    final out = <TempReading>[];
    final extruders = _extruders;
    for (final e in extruders) {
      final o = obj(e);
      final t = _num(o['temperature']);
      if (t == null) continue;
      final i = _extruderIndex(e);
      out.add(TempReading(
        id: e,
        label: extruders.length > 1 ? 'Tool ${i + 1}' : 'Nozzle',
        actual: t,
        target: _num(o['target']),
      ));
    }
    final bed = obj('heater_bed');
    final bt = _num(bed['temperature']);
    if (bt != null) {
      out.add(TempReading(id: 'bed', label: 'Bed', actual: bt, target: _num(bed['target'])));
    }
    for (final name in objects.keys) {
      final lower = name.toLowerCase();
      final isChamber = (name.startsWith('temperature_sensor ') ||
              name.startsWith('heater_generic ')) &&
          (lower.contains('chamber') || lower.contains('cavity'));
      if (!isChamber) continue;
      final t = _num(obj(name)['temperature']);
      if (t == null) continue;
      out.add(TempReading(
        id: 'chamber',
        label: 'Chamber',
        actual: t,
        target: name.startsWith('heater_generic ') ? _num(obj(name)['target']) : null,
      ));
      break;
    }
    return out;
  }

  List<ToolInfo> _tools() {
    final extruders = _extruders;
    if (extruders.length < 2) return const [];
    final active = obj('toolhead')['extruder'] as String?;
    final cfg = obj('print_task_config');
    List? list(String k) => cfg[k] is List ? cfg[k] as List : null;
    final exist = list('filament_exist');
    final types = list('filament_type');
    final subTypes = list('filament_sub_type');
    final colors = list('filament_color_rgba');
    return [
      for (final e in extruders)
        () {
          final i = _extruderIndex(e);
          final loaded = exist != null && i < exist.length ? exist[i] == true : null;
          FilamentInfo? filament;
          if (types != null && i < types.length && loaded != false) {
            filament = FilamentInfo(
              type: types[i] as String?,
              name: subTypes != null && i < subTypes.length ? subTypes[i] as String? : null,
              colorArgb: colors != null && i < colors.length
                  ? rgbaToArgb(colors[i] as String?)
                  : null,
            );
          }
          return ToolInfo(
              index: i, active: e == active, filament: filament, loaded: loaded, tempId: e);
        }(),
    ];
  }
}

/// Moonraker's `server/webcams/list` entries -> cameras we can show.
/// [webBase] is the web server (port 80 on the U1), where relative URLs live.
List<CameraConfig> camerasFromWebcams(List<Object?> webcams, Uri webBase) {
  final out = <CameraConfig>[];
  for (final w in webcams.whereType<Map>()) {
    if (w['enabled'] == false) continue;
    final service = (w['service'] as String? ?? '').toLowerCase();
    // iframe entries are web pages (the U1's touchscreen mirror), not cameras.
    if (service == 'iframe') continue;
    final stream = w['stream_url'] as String? ?? '';
    final snapshot = w['snapshot_url'] as String? ?? '';
    // An IP camera the user added in Fluidd/Mainsail (stock U1 has one
    // slot for it); the app plays RTSP itself.
    if (service == 'rtsp' || stream.startsWith('rtsp://') || stream.startsWith('rtsps://')) {
      final url = Uri.tryParse(stream);
      if (url == null || url.host.isEmpty) continue;
      out.add(CameraConfig(
        id: 'printer:${w['uid'] ?? w['name']}',
        name: (w['name'] as String?) ?? 'Camera',
        kind: CameraKind.rtsp,
        url: url,
        snapshotUrl: snapshot.isEmpty ? null : webBase.resolve(snapshot),
        rotation: _int(w['rotation']) ?? 0,
        flipHorizontal: w['flip_horizontal'] == true,
        flipVertical: w['flip_vertical'] == true,
        fromPrinter: true,
      ));
      continue;
    }
    // Creality K2: listed as camera-streamer, but it only speaks Creality's
    // own WebRTC signalling (CrealityWebRtc).
    if (stream.contains('/call/webrtc_local')) {
      out.add(CameraConfig(
        id: 'printer:${w['uid'] ?? w['name']}',
        name: (w['name'] as String?) ?? 'Camera',
        kind: CameraKind.crealityWebrtc,
        url: webBase.resolve(stream),
        rotation: _int(w['rotation']) ?? 0,
        flipHorizontal: w['flip_horizontal'] == true,
        flipVertical: w['flip_vertical'] == true,
        fromPrinter: true,
      ));
      continue;
    }
    Uri? mjpeg;
    Uri? webrtc;
    if (service.contains('camerastreamer') || service == 'camera-streamer') {
      if (stream.contains('webrtc')) {
        webrtc = webBase.resolve(stream);
      } else if (snapshot.endsWith('snapshot.jpg')) {
        webrtc = webBase.resolve(snapshot.replaceFirst(RegExp(r'snapshot\.jpg$'), 'webrtc'));
      }
      // camera-streamer serves MJPEG next to its snapshot (spike notes).
      if (snapshot.endsWith('snapshot.jpg')) {
        mjpeg = webBase.resolve(snapshot.replaceFirst(RegExp(r'snapshot\.jpg$'), 'stream.mjpg'));
      }
    } else if (service.startsWith('mjpegstreamer') ||
        service == 'uv4l-mjpeg' ||
        service == 'ustreamer') {
      if (stream.isNotEmpty) mjpeg = webBase.resolve(stream);
    }
    final snap = snapshot.isEmpty ? null : webBase.resolve(snapshot);
    if (mjpeg == null && snap == null) continue; // iframe, HLS, WebRTC-only: later
    out.add(CameraConfig(
      id: 'printer:${w['uid'] ?? w['name']}',
      name: (w['name'] as String?) ?? 'Camera',
      kind: mjpeg != null ? CameraKind.mjpeg : CameraKind.snapshot,
      url: mjpeg ?? snap!,
      snapshotUrl: snap,
      webrtcUrl: mjpeg != null ? webrtc : null,
      rotation: _int(w['rotation']) ?? 0,
      flipHorizontal: w['flip_horizontal'] == true,
      flipVertical: w['flip_vertical'] == true,
      fromPrinter: true,
    ));
  }
  return out;
}

/// Stock Snapmaker U1 firmware runs no webcam server; its chamber camera
/// writes a 1080p still to `camera/monitor.jpg`, which Moonraker serves.
/// Woken by [keepAwake] (`camera.start_monitor`), it rewrites the file
/// about 5 times a second for about 6 minutes; otherwise it may not change
/// for a long time. Only used when the printer reported no camera of its own.
CameraConfig monitorCamera(Uri apiBase, {Future<void> Function()? keepAwake}) {
  final url = apiBase.replace(path: '/server/files/camera/monitor.jpg');
  return CameraConfig(
    id: 'printer:monitor',
    name: 'Chamber',
    kind: CameraKind.snapshot,
    url: url,
    snapshotUrl: url,
    fromPrinter: true,
    keepAwake: keepAwake,
  );
}

/// Creality's Klipper has its own bed probe, `prtouch` (K1: v2, K2: v3).
bool isCrealityPrinter(List<String> objects) => objects.any((o) => o.startsWith('prtouch'));

/// A Creality K2's built-in camera (WebRTC on port 8000, see CrealityWebRtc).
CameraConfig crealityCamera(String host) => CameraConfig(
      id: 'printer:creality',
      name: 'Camera',
      kind: CameraKind.crealityWebrtc,
      url: Uri(scheme: 'http', host: host, port: 8000, path: '/call/webrtc_local'),
      fromPrinter: true,
    );

int _extruderIndex(String name) =>
    name == 'extruder' ? 0 : int.tryParse(name.substring(8)) ?? 0;

double? _num(Object? v) => v is num ? v.toDouble() : null;
int? _int(Object? v) => v is num ? v.toInt() : null;
Duration _secs(num s) => Duration(milliseconds: (s * 1000).round());
