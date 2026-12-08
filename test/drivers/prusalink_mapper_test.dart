import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/drivers/printer/prusalink/prusalink_mapper.dart';

Map<String, Object?> _body(String name) =>
    ((jsonDecode(File('test/fixtures/prusalink/mk3_9s/$name').readAsStringSync()) as Map)['body'] as Map)
        .cast<String, Object?>();

final _base = Uri.parse('http://192.168.1.50');

void main() {
  test('idle MK3.9S', () {
    final s = PrusaLinkState()
      ..status = _body('v1_status.json')
      ..material = ((_body('legacy_printer.json')['telemetry'] as Map)['material'] as String);
    final st = s.toStatus(base: _base);
    expect(st.state, PrintState.idle);
    expect(st.job, isNull);
    expect(st.temps.map((t) => t.id), ['nozzle', 'bed']);
    expect(st.temps.first.actual, 22.0);
    expect(st.tools, hasLength(1));
    expect(st.tools.single.displayLabel, 'Nozzle');
    expect(st.tools.single.tempId, 'nozzle');
    expect(st.tools.single.filament?.type, 'PLA');
  });

  test('no filament shown when the printer reports none', () {
    final s = PrusaLinkState()
      ..status = _body('v1_status.json')
      ..material = '---';
    expect(s.toStatus(base: _base).tools, isEmpty);
  });

  test('printing with a job and thumbnail', () {
    final s = PrusaLinkState()
      ..status = {
        'printer': {'state': 'PRINTING', 'temp_nozzle': 215.0, 'target_nozzle': 215.0, 'temp_bed': 60.0, 'target_bed': 60.0},
        'job': {'id': 7, 'progress': 42.0, 'time_remaining': 1800, 'time_printing': 1200},
      }
      ..job = {
        'id': 7,
        'progress': 42.0,
        'time_remaining': 1800,
        'time_printing': 1200,
        'file': {
          'name': 'SANTA~1.BGC',
          'display_name': 'santa_hat.bgcode',
          'refs': {'thumbnail': '/thumb/s/usb/SANTA~1.BGC'},
        },
      };
    final st = s.toStatus(base: _base);
    expect(st.state, PrintState.printing);
    expect(st.job!.fileName, 'santa_hat.bgcode');
    expect(st.job!.progress, closeTo(0.42, 1e-9));
    expect(st.job!.remaining, const Duration(minutes: 30));
    expect(st.job!.elapsed, const Duration(minutes: 20));
    expect(st.job!.thumbnailUrl.toString(), 'http://192.168.1.50/thumb/s/usb/SANTA~1.BGC');
  });

  test('attention and stopped states', () {
    final s = PrusaLinkState()..status = {'printer': {'state': 'ATTENTION'}};
    expect(s.toStatus(base: _base).state, PrintState.paused);
    expect(s.toStatus(base: _base).message, isNotNull);
    s.status = {'printer': {'state': 'STOPPED'}};
    expect(s.toStatus(base: _base).state, PrintState.cancelled);
  });
}
