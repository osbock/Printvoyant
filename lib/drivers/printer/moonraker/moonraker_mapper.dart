// Turns Moonraker's printer objects into a PrinterStatus. Pure Dart, no I/O,
// so it is tested against recorded fixtures. Field meanings and the U1
// quirks are in docs/spikes/m0-u1-moonraker.md.

import '../../../core/colors.dart';
import '../../../core/models.dart';
import '../../../core/printer_control.dart';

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
    'gcode_move',
    'fan',
    // Snapmaker U1: the top cover's fans.
    'purifier',
    'exclude_object',
    'bed_mesh',
    'extruder_offset_calibration',
  };
  if (exact.contains(name)) return true;
  if (RegExp(r'^extruder\d*$').hasMatch(name)) return true;
  return name.startsWith('temperature_sensor ') ||
      name.startsWith('heater_generic ') ||
      name.startsWith('fan_generic ') ||
      name.startsWith('led ') ||
      // Snapmaker U1: toolhead filament sensors and the feeders' state.
      name.startsWith('filament_motion_sensor ') ||
      name.startsWith('filament_feed ');
}

/// Field lists for the subscription (null = all fields). [motion] adds the
/// toolhead's position and limits, for the panel's Movement page: left out
/// otherwise, as the position changes many times a second while printing.
Map<String, List<String>?> subscriptionFor(Iterable<String> available, {bool motion = false}) => {
      for (final o in available.where(wantedObject))
        o: switch (o) {
          'toolhead' => [
              'extruder',
              'homed_axes',
              if (motion) ...['position', 'axis_minimum', 'axis_maximum'],
            ],
          'gcode_move' => ['speed_factor'],
          'fan' => ['speed'],
          'purifier' => ['power_detected', 'mode'],
          'exclude_object' => ['objects', 'excluded_objects', 'current_object'],
          'bed_mesh' => ['progress'],
          'extruder_offset_calibration' => ['calibration_step'],
          _ when o.startsWith('fan_generic ') => ['speed'],
          _ when o.startsWith('led ') => ['color_data'],
          _ when o.startsWith('filament_motion_sensor ') => ['filament_detected'],
          'virtual_sdcard' => ['progress', 'is_active', 'file_path'],
          'print_task_config' => [
              'filament_exist',
              'filament_type',
              'filament_sub_type',
              'filament_color_rgba',
              'filament_vendor',
              'extruder_map_table',
            ],
          _ when o.startsWith('extruder') => ['temperature', 'target'],
          _ => null,
        },
    };

class MoonrakerState {
  /// Merged printer objects: name -> fields.
  final Map<String, Map<String, Object?>> objects = {};

  /// Klipper's `configfile.settings` (limits), fetched once per connect.
  Map<String, Object?> settings = const {};

  /// `server/files/metadata` result for the current file, if fetched.
  Map<String, Object?>? fileMetadata;
  String? metadataFor;

  /// Merges a full query result or a `notify_status_update` delta.
  void merge(Map<String, Object?> status) {
    status.forEach((name, fields) {
      if (fields is! Map) return;
      _mergeInto(objects.putIfAbsent(name, () => {}), fields);
    });
  }

  /// Deltas only carry what changed, also inside nested fields (the U1's
  /// `filament_feed left: {extruder1: {channel_state: …}}`).
  static void _mergeInto(Map<String, Object?> target, Map fields) {
    fields.forEach((k, v) {
      final old = target[k];
      if (v is Map && old is Map<String, Object?>) {
        _mergeInto(old, v);
      } else {
        target[k as String] = v is Map ? _deepCopy(v) : v;
      }
    });
  }

  static Map<String, Object?> _deepCopy(Map m) => {
        for (final e in m.entries) e.key as String: e.value is Map ? _deepCopy(e.value as Map) : e.value,
      };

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
    final fans = _fans();
    return PrinterStatus(
      connection: connection,
      state: state,
      job: _job(state, apiBase),
      temps: temps,
      tools: tools,
      message: message,
      updatedAt: now ?? DateTime.now(),
      lightOn: _lightOn(),
      fans: fans,
      topCover: _topCover(fans),
      objects: _objects(state),
      bedLevel: _bedLevel(),
      offsetStep: obj('extruder_offset_calibration')['calibration_step'] as String?,
      speedFactor: _num(obj('gcode_move')['speed_factor']),
      homedAxes: obj('toolhead')['homed_axes'] as String?,
      position: _xyz(obj('toolhead')['position']),
      axisMin: _xyz(obj('toolhead')['axis_minimum']),
      axisMax: _xyz(obj('toolhead')['axis_maximum']),
    );
  }

  /// The chamber light: a Klipper `led` with a light-like name (the U1's
  /// `cavity_led`), or the only one there is.
  String? get lightName {
    final leds = objects.keys.where((k) => k.startsWith('led ')).toList();
    final named = leds.where((k) => RegExp('cavity|chamber|light|case').hasMatch(k)).firstOrNull;
    final name = named ?? (leds.length == 1 ? leds.single : null);
    return name?.substring(4);
  }

  bool? _lightOn() {
    final name = lightName;
    if (name == null) return null;
    final data = obj('led $name')['color_data'];
    if (data is! List) return null;
    return data.any((px) => px is List && px.any((c) => c is num && c > 0));
  }

  BedLevelProgress? _bedLevel() {
    final p = obj('bed_mesh')['progress'];
    if (p is! Map || p['probe_state'] is! String) return null;
    final left = _num(p['preheat_remaining_time']);
    return BedLevelProgress(
      stage: p['probe_state'] as String,
      point: _int(p['current_point']),
      points: _int(p['total_points']),
      preheatLeft: left == null ? null : Duration(seconds: left.round()),
    );
  }

  /// The running print's objects (exclude_object), none when idle.
  List<PrintObject> _objects(PrintState state) {
    if (state == PrintState.idle) return const [];
    final ex = obj('exclude_object');
    final skipped = {
      for (final n in ex['excluded_objects'] as List? ?? const []) '$n',
    };
    (double, double)? point(Object? p) => p is List &&
            p.length >= 2 &&
            p[0] is num &&
            p[1] is num
        ? ((p[0] as num).toDouble(), (p[1] as num).toDouble())
        : null;
    return [
      for (final o in (ex['objects'] as List? ?? const []).whereType<Map>())
        if (o['name'] is String)
          PrintObject(
            name: o['name'] as String,
            center: point(o['center']),
            outline: [
              for (final p in o['polygon'] as List? ?? const [])
                ?point(p),
            ],
            skipped: skipped.contains(o['name']),
            current: ex['current_object'] == o['name'],
          ),
    ];
  }

  /// The U1's top cover, when one is connected (`purifier.power_detected`).
  TopCover? _topCover(List<FanReading> fans) {
    final p = obj('purifier');
    if (p['power_detected'] != true) return null;
    FanReading? fan(String id) => fans.where((f) => f.id == id).firstOrNull;
    final exhaust = fan('exhaust_fan');
    final recirculation = fan('circulation_fan');
    if (exhaust == null || recirculation == null) return null;
    return TopCover(
      exhaust: exhaust,
      recirculation: recirculation,
      // Only the modes seen on the U1's screen (PANEL_SPEC §6.2).
      mode: switch (p['mode']) {
        0 => 'Idle',
        1 => 'External circulation',
        _ => null,
      },
    );
  }

  /// The top cover's fans go through Snapmaker's own call, as the U1's
  /// screen sends it, not G-code. Null for every other command.
  Map<String, Object?>? purifierParams(ControlCommand command) {
    if (command is! SetFan || obj('purifier')['power_detected'] != true) return null;
    final fan = switch (command.fanId) {
      'exhaust_fan' => 'exhaust',
      'circulation_fan' => 'inner',
      _ => null,
    };
    if (fan == null) return null;
    return {'fan': fan, 'speed': (command.speed.clamp(0.0, 1.0) * 100).round()};
  }

  /// The part fan (`fan`) and `fan_generic`s, which G-code can set.
  /// On the U1 `fan` cools toolhead 1 and `fan_generic eN_fan` toolhead N+1.
  List<FanReading> _fans() {
    final out = <FanReading>[];
    final part = _num(obj('fan')['speed']);
    if (part != null) {
      out.add(FanReading(
          id: 'fan', label: 'Part fan', speed: part, settable: true, toolTempId: 'extruder'));
    }
    for (final name in objects.keys.where((k) => k.startsWith('fan_generic '))) {
      final speed = _num(obj(name)['speed']);
      if (speed == null) continue;
      final id = name.substring(12);
      final tool = RegExp(r'^e(\d+)_fan$').firstMatch(id);
      final index = tool == null ? null : int.parse(tool[1]!);
      out.add(FanReading(
        id: id,
        label: index == null ? _words(id) : 'Part fan ${index + 1}',
        speed: speed,
        settable: true,
        toolTempId: index == null ? null : (index == 0 ? 'extruder' : 'extruder$index'),
      ));
    }
    return out;
  }

  /// [maxTemp] for a heater, from the printer's config.
  double? _maxTemp(String object) {
    final cfg = settings[object];
    return cfg is Map ? _num(cfg['max_temp']) : null;
  }

  /// The G-code for [command], checked against what the printer reports.
  /// Emergency stop and restart are JSON-RPC calls, not G-code (null).
  String? gcodeFor(ControlCommand command) {
    switch (command) {
      case Home(:final axes):
        if (axes.isEmpty) return 'G28';
        final letters = [
          for (final a in MotionAxis.values)
            if (axes.contains(a)) a.name.toUpperCase()
        ];
        return 'G28 ${letters.join(' ')}';
      case Jog(:final axis, :final mm):
        final i = axis.index;
        final letter = axis.name.toUpperCase();
        final homed = obj('toolhead')['homed_axes'] as String? ?? '';
        if (!homed.contains(axis.name)) throw ControlRejected('Home $letter first');
        final pos = _xyz(obj('toolhead')['position']);
        final lo = _xyz(obj('toolhead')['axis_minimum']);
        final hi = _xyz(obj('toolhead')['axis_maximum']);
        var move = mm;
        if (pos != null && lo != null && hi != null) {
          // Stop at the limit rather than let Klipper refuse the whole move.
          move = (pos[i] + mm).clamp(lo[i], hi[i]) - pos[i];
          if (move.abs() < 0.001) throw ControlRejected('$letter is at its limit');
        }
        final feed = axis == MotionAxis.z ? 600 : 6000;
        return 'SAVE_GCODE_STATE NAME=printvoyant_jog\n'
            'G91\n'
            'G1 $letter${_fmt(move)} F$feed\n'
            'RESTORE_GCODE_STATE NAME=printvoyant_jog';
      case SetTarget(:final heaterId, :final celsius):
        final heater = switch (heaterId) {
          'bed' => 'heater_bed',
          'chamber' => objects.keys
              .where((k) => k.startsWith('heater_generic ') && RegExp('chamber|cavity').hasMatch(k))
              .firstOrNull,
          _ when RegExp(r'^extruder\d*$').hasMatch(heaterId) => heaterId,
          _ => null,
        };
        if (heater == null || !objects.containsKey(heater)) {
          throw ControlRejected('This printer has no heater "$heaterId"');
        }
        final max = _maxTemp(heater);
        if (celsius < 0) throw const ControlRejected('A target can\'t be below 0°C');
        if (max != null && celsius > max) {
          throw ControlRejected('The highest it allows is ${max.round()}°C');
        }
        final name = heater.startsWith('heater_generic ') ? heater.substring(15) : heater;
        return 'SET_HEATER_TEMPERATURE HEATER=$name TARGET=${_fmt(celsius)}';
      case SetFan(:final fanId, :final speed):
        final s = speed.clamp(0.0, 1.0);
        if (fanId == 'fan') return 'M106 S${(s * 255).round()}';
        if (!objects.containsKey('fan_generic $fanId')) {
          throw ControlRejected('This printer has no fan "$fanId"');
        }
        return 'SET_FAN_SPEED FAN=$fanId SPEED=${_fmt(s)}';
      case SetSpeedFactor(:final factor):
        if (factor <= 0) throw const ControlRejected('Speed must be above 0 %');
        return 'M220 S${(factor * 100).round()}';
      case SetLight(:final on):
        final name = lightName;
        if (name == null) throw const ControlRejected('This printer has no light it reports');
        final v = on ? 1 : 0;
        return 'SET_LED LED=$name RED=$v GREEN=$v BLUE=$v WHITE=$v';
      case MotorsOff():
        return 'M84';
      case ClearJob():
        return 'SDCARD_RESET_FILE';
      case OffsetCalibration(:final action, :final tool):
        _checkTool(tool);
        // As the U1's screen sends them (PANEL_SPEC §6.2).
        const a = 'EXTRUDER_OFFSET_ACTION';
        return switch (action) {
          OffsetAction.prestart => '${a}_PRESTART',
          OffsetAction.heat => '${a}_HEAT TOOL_ID=T$tool',
          OffsetAction.autoClean => '${a}_AUTO_CLEAN TOOL_ID=T$tool SAFE_MOVE_Y_POS=250',
          OffsetAction.manualClean => '${a}_MANUAL_CLEAN TOOL_ID=T$tool',
          OffsetAction.waitCool => '${a}_WAIT_COOL TOOL_ID=T$tool TEMP=140',
          OffsetAction.detectPlate => '${a}_DETECT_PLATE PRESENCE=0',
          OffsetAction.probe => '${a}_PROBE_CALIBRATE TOOL_ID=T$tool',
          OffsetAction.exit => '${a}_EXIT',
        };
      case SkipObjects(:final names):
        final known = {
          for (final o in (obj('exclude_object')['objects'] as List? ?? const []).whereType<Map>())
            '${o['name']}',
        };
        final unknown = names.where((n) => !known.contains(n) || n.contains(RegExp(r'\s')));
        if (names.isEmpty || unknown.isNotEmpty) {
          throw ControlRejected('The print has no object ${unknown.firstOrNull ?? ''}'.trim());
        }
        // As Mainsail and Fluidd send it.
        return [for (final n in names) 'EXCLUDE_OBJECT NAME=$n'].join('\n');
      case SetFilament(:final tool, :final type, :final subtype, :final vendor, :final colorArgb):
        _checkTool(tool);
        String clean(String s) => s.replaceAll(RegExp(r"[^A-Za-z0-9 +._-]"), '');
        final rgba = (((colorArgb & 0xFFFFFF) << 8) | 0xFF).toRadixString(16).padLeft(8, '0').toUpperCase();
        // Two lines, as the U1's own filament editor sends them.
        return 'SET_PRINT_FILAMENT_CONFIG CONFIG_EXTRUDER=$tool VENDOR=${clean(vendor)} '
            "FILAMENT_TYPE=${clean(type)} FILAMENT_SUBTYPE='${clean(subtype)}'\n"
            'SET_PRINT_FILAMENT_CONFIG CONFIG_EXTRUDER=$tool FILAMENT_COLOR_RGBA=$rgba';
      case EmergencyStop() || FirmwareRestart() || LoadFilament() || UnloadFilament() || LevelBed() || CalibrateVibration():
        return null;
    }
  }

  /// The steps of a filament load or unload, each sent once the one before
  /// has finished, as the U1's screen does (PANEL_SPEC §5.1). The last one
  /// (STOP) also goes out if a step fails. Null for other commands.
  List<String>? feedSteps(ControlCommand command) {
    switch (command) {
      case LoadFilament(:final tool):
        _checkTool(tool);
        return [
          'AUTO_FEEDING_BATCH ACTION=START',
          'AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=$tool LOAD=1',
          'AUTO_FEEDING_BATCH ACTION=STOP',
        ];
      case UnloadFilament(:final tool):
        _checkTool(tool);
        return [
          'AUTO_FEEDING_BATCH ACTION=START',
          'AUTO_FEEDING_BATCH ACTION=DOING STAGE=prepare EXTRUDER=$tool UNLOAD=1',
          'AUTO_FEEDING_BATCH ACTION=DOING STAGE=doing EXTRUDER=$tool UNLOAD=1',
          'AUTO_FEEDING_BATCH ACTION=STOP',
        ];
      case CalibrateVibration():
        final homed = obj('toolhead')['homed_axes'] as String? ?? '';
        // As the U1's screen sends them (PANEL_SPEC §6.2). The U1's
        // SHAPER_CALIBRATE macro saves without a restart.
        return [
          'M107 P2\nM107',
          if (!(homed.contains('x') && homed.contains('y') && homed.contains('z'))) 'G28',
          'SHAPER_CALIBRATE',
          // Nothing to undo afterwards; waits for the moves to finish.
          'M400',
        ];
      case LevelBed():
        final homed = obj('toolhead')['homed_axes'] as String? ?? '';
        // As the U1's screen sends them (PANEL_SPEC §6.2).
        return [
          'M140 S55',
          if (!(homed.contains('x') && homed.contains('y') && homed.contains('z'))) 'G28',
          'T0 A0',
          'DETECT_BED_PLATE PRESENCE=1',
          [
            'G90',
            'G0 Z10 F10000',
            'ROUGHLY_CLEAN_NOZZLE_WITH_DISCARD',
            'G0 Z5 F10000',
            'FINELY_CLEAN_NOZZLE_STAGE_1',
            'G0 Z5 F10000',
            'ROUGHLY_CLEAN_NOZZLE',
            'G0 Z5 F10000',
            'FINELY_CLEAN_NOZZLE_STAGE_2',
            'M83',
            'M109 S130',
            'M190 S55',
            'M106 S0',
            'G90',
            'G0 Z5 F10000',
            'MOVE_TO_DISCARD_FILAMENT_POSITION',
            'INNER_CUTOFF_BASE_DISCARD',
            'INNER_ROUGHLY_CLEAN_NOZZLE_BASE_DISCARD',
            'INNER_ROUGHLY_CLEAN_NOZZLE_BASE_DISCARD',
            'MOVE_TO_XY_IDLE_POSITION_EXTRUDER',
          ].join('\n'),
          'BED_MESH_CALIBRATE',
          // Heaters off, also after a failure.
          'M140 S0\nSET_HEATER_TEMPERATURE HEATER=extruder TARGET=0',
        ];
      default:
        return null;
    }
  }

  void _checkTool(int tool) {
    if (tool < 0 || tool >= _extruders.length) {
      throw ControlRejected('This printer has no toolhead ${tool + 1}');
    }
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
      filePath: name,
      toolMap: switch (obj('print_task_config')['extruder_map_table']) {
        final List<Object?> t => {
          for (final (i, v) in t.indexed)
            if (v is num) i: v.toInt(),
        },
        _ => null,
      },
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
        maxTemp: _maxTemp(e),
      ));
    }
    final bed = obj('heater_bed');
    final bt = _num(bed['temperature']);
    if (bt != null) {
      out.add(TempReading(
          id: 'bed',
          label: 'Bed',
          actual: bt,
          target: _num(bed['target']),
          maxTemp: _maxTemp('heater_bed')));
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
        maxTemp: _maxTemp(name),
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
    final vendors = list('filament_vendor');
    final colors = list('filament_color_rgba');
    // U1 feeders: `filament_feed left|right` -> {extruderN: {channel_state}}.
    final feed = <int, String>{};
    for (final name in objects.keys.where((k) => k.startsWith('filament_feed '))) {
      obj(name).forEach((k, v) {
        final n = RegExp(r'^extruder(\d+)$').firstMatch(k);
        final state = v is Map ? v['channel_state'] : null;
        if (n != null && state is String) feed[int.parse(n.group(1)!)] = state;
      });
    }
    return [
      for (final e in extruders)
        () {
          final i = _extruderIndex(e);
          final sensor = obj('filament_motion_sensor e${i}_filament')['filament_detected'];
          final feedState = feed[i];
          // What the U1's own screen shows: the toolhead's sensor, except
          // that an unload that has finished counts as out even before the
          // filament is pulled clear. print_task_config's filament_exist is
          // the editor's setting and stays true after an unload.
          final bool? loaded;
          if (sensor == false || _feedEmpty(feedState)) {
            loaded = false;
          } else if (sensor == true) {
            loaded = true;
          } else {
            loaded = exist != null && i < exist.length ? exist[i] == true : null;
          }
          FilamentInfo? filament;
          if (types != null && i < types.length) {
            filament = FilamentInfo(
              type: types[i] as String?,
              name: subTypes != null && i < subTypes.length ? subTypes[i] as String? : null,
              vendor: vendors != null && i < vendors.length ? vendors[i] as String? : null,
              colorArgb: colors != null && i < colors.length
                  ? rgbaToArgb(colors[i] as String?)
                  : null,
            );
          }
          return ToolInfo(
              index: i,
              active: e == active,
              filament: filament,
              loaded: loaded,
              feedState: feedState,
              tempId: e);
        }(),
    ];
  }

  static bool _feedEmpty(String? s) =>
      s == 'unload_finish' || s == 'wait_insert' || (s != null && s.startsWith('preload_'));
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

/// `cavity_fan` -> `Cavity fan`.
String _words(String id) {
  final s = id.replaceAll('_', ' ').trim();
  return s.isEmpty ? id : s[0].toUpperCase() + s.substring(1);
}

/// [x, y, z] of a Klipper position list (which has e as a fourth).
List<double>? _xyz(Object? v) {
  if (v is! List || v.length < 3 || v.take(3).any((e) => e is! num)) return null;
  return [for (final e in v.take(3)) (e as num).toDouble()];
}

/// A number for G-code: no trailing zeros, at most 3 decimals.
String _fmt(num v) {
  final s = v.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
  return s == '-0' ? '0' : s;
}

double? _num(Object? v) => v is num ? v.toDouble() : null;
int? _int(Object? v) => v is num ? v.toInt() : null;
Duration _secs(num s) => Duration(milliseconds: (s * 1000).round());
