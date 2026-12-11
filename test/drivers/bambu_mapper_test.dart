import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/drivers/camera/frame_source.dart';
import 'package:printvoyant/drivers/printer/bambu/bambu_mapper.dart';

Map<String, Object?> _json(String name) =>
    (jsonDecode(File('test/fixtures/bambu/a1_mini/$name').readAsStringSync()) as Map)
        .cast<String, Object?>();

BambuState _idle() {
  final s = BambuState()..merge(_json('mqtt_pushall_idle.json'));
  final messages = (_json('mqtt_messages_idle.json')['messages'] as List).cast<Map>();
  final info = messages.map((m) => m['msg'] as Map).firstWhere((m) => m.containsKey('info'));
  s.readVersion((info['info'] as Map).cast<String, Object?>());
  return s;
}

void main() {
  test('idle A1 mini report', () {
    final s = _idle();
    expect(s.model, 'Bambu Lab A1 mini');
    expect(s.usesJpegCamera, isTrue);
    expect(s.hasChamberSensor, isFalse);
    final st = s.toStatus();
    expect(st.state, PrintState.idle);
    expect(st.job, isNull);
    expect(st.temps.map((t) => t.id), ['nozzle', 'bed']); // dummy chamber left out
    expect(st.temps.first.actual, closeTo(20.97, 0.01));
    // AMS lite slots plus the external spool.
    expect(st.tools.last.displayLabel, 'Ext');
    expect(st.tools.first.displayLabel, 'Slot 1');
    expect(st.tools.first.filament?.type, 'PLA');
    expect(st.tools.first.filament?.colorArgb, 0xFF104831);
    expect(st.tools.every((t) => t.tempId == null), isTrue);
    expect(st.message, isNull);
  });

  test('deltas from the idle capture keep the full state', () {
    final s = _idle();
    final messages = (_json('mqtt_messages_idle.json')['messages'] as List).cast<Map>();
    for (final m in messages) {
      final p = (m['msg'] as Map)['print'];
      if (p is Map) s.merge(p.cast<String, Object?>());
    }
    final st = s.toStatus();
    expect(st.state, PrintState.idle);
    expect(st.tools, isNotEmpty);
    expect(st.temps, hasLength(2));
  });

  test('print start, run and finish', () {
    final s = _idle()
      ..merge({'gcode_state': 'PREPARE', 'subtask_name': 'santa_hat', 'mc_percent': 0});
    expect(s.toStatus().state, PrintState.preparing);
    s.merge({'gcode_state': 'RUNNING', 'layer_num': 0, 'total_layer_num': 120});
    expect(s.toStatus().state, PrintState.preparing);
    s.merge({'layer_num': 30, 'mc_percent': 25, 'mc_remaining_time': 42});
    final st = s.toStatus();
    expect(st.state, PrintState.printing);
    expect(st.job!.fileName, 'santa_hat');
    expect(st.job!.progress, 0.25);
    expect(st.job!.remaining, const Duration(minutes: 42));
    expect(st.job!.currentLayer, 30);
    expect(st.job!.totalLayers, 120);
    s.merge({'gcode_state': 'FINISH', 'mc_percent': 100, 'mc_remaining_time': 0});
    expect(s.toStatus().state, PrintState.finished);
    expect(s.toStatus().job!.progress, 1.0);
  });

  test('X1 chamber from device.ctc (newer firmware), dummy chamber_temper ignored', () {
    final s = BambuState()
      ..model = 'Bambu Lab X1-Carbon'
      ..merge({
        'gcode_state': 'IDLE',
        'nozzle_temper': 25,
        'bed_temper': 21,
        'device': {
          'bed': {'info': {'temp': 21}},
          'ctc': {'info': {'temp': 25}, 'state': 0},
        },
      });
    expect(s.toStatus().temps.map((t) => t.id), ['nozzle', 'bed', 'chamber']);
    expect(s.toStatus().temps.last.actual, 25);
    s.merge({'chamber_temper': 5}); // device.ctc wins
    expect(s.toStatus().temps.last.actual, 25);
    // Older X1 firmware: chamber_temper only.
    final old = BambuState()
      ..model = 'Bambu Lab X1-Carbon'
      ..merge({'gcode_state': 'IDLE', 'chamber_temper': 31});
    expect(old.toStatus().temps.single.actual, 31);
  });

  test('failed with and without an error', () {
    final s = _idle()..merge({'gcode_state': 'FAILED', 'subtask_name': 'x'});
    expect(s.toStatus().state, PrintState.cancelled);
    s.merge({'print_error': 0x07008011});
    expect(s.toStatus().state, PrintState.error);
    expect(s.toStatus().message, contains('07008011'));
  });

  test('a cancel sets an error code, but it is a cancel', () {
    for (final code in [0x0300400C, 0x0500400E]) {
      final s = _idle()..merge({'gcode_state': 'FAILED', 'subtask_name': 'x', 'print_error': code});
      expect(s.toStatus().state, PrintState.cancelled);
      expect(s.toStatus().message, 'Print cancelled');
    }
  });

  test('port-6000 frames split across chunks', () {
    Uint8List frame(List<int> jpeg) {
      final b = BytesBuilder()
        ..add([jpeg.length & 0xff, (jpeg.length >> 8) & 0xff, (jpeg.length >> 16) & 0xff])
        ..add(List.filled(13, 0))
        ..add(jpeg);
      return b.toBytes();
    }

    final a = [0xFF, 0xD8, 1, 2, 3, 0xFF, 0xD9];
    final b = [0xFF, 0xD8, 9, 0xFF, 0xD9];
    final all = [...frame(a), ...frame(b)];
    final r = BambuFrameReader();
    final out = <Uint8List>[];
    for (var i = 0; i < all.length; i += 5) {
      out.addAll(r.add(all.sublist(i, i + 5 > all.length ? all.length : i + 5)));
    }
    expect(out.map((f) => f.toList()), [a, b]);
  });
}
