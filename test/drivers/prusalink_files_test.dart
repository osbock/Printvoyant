import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/drivers/printer/prusalink/prusalink_driver.dart';
import 'package:printvoyant/drivers/printer/prusalink/prusalink_files.dart';

void main() {
  final listing = (jsonDecode(File('test/fixtures/prusalink/mk3_9s/files_usb.json').readAsStringSync()) as Map)
      .cast<String, Object?>();
  final base = Uri.parse('http://192.168.1.168');

  test('display names, newest first, thumbnails, name parsing', () {
    final files = filesFromPrusaListing(listing, '', base);
    expect(files.map((f) => f.name), [
      'print3d_test_menorah.gcode',
      'rings-test-6_0.4n_0.2mm_PLA_MK3.9S_17m.bgcode',
      'RA2 Lifter-v3_2_0.4n_0.2mm_PLA_MK3.9S_51m.bgcode',
    ]);
    final rings = files[1];
    expect(rings.path, 'RINGS-~1.BGC');
    expect(rings.estimate, const Duration(minutes: 17));
    expect(rings.filaments.single.type, 'PLA');
    expect(rings.thumbnailUrl.toString(), 'http://192.168.1.168/thumb/l/usb/RINGS-~1.BGC');
    expect(files[0].estimate, isNull);
    expect(files[0].filaments, isEmpty);
  });

  test('PrusaSlicer name variants', () {
    expect(parsePrusaSlicerName('a_0.6n_0.3mm_PETG_COREONE_1d2h5m.bgcode'),
        (estimate: const Duration(days: 1, hours: 2, minutes: 5), material: 'PETG'));
    expect(parsePrusaSlicerName('x_0.4n_0.15mm_PLA_MK4S_45s.gcode').estimate, const Duration(seconds: 45));
    expect(parsePrusaSlicerName('benchy.gcode'), (estimate: null, material: null));
  });

  test('folders, and start uses the short path', () async {
    final requests = <String>[];
    final client = MockClient((r) async {
      requests.add('${r.method} ${r.url.path}');
      switch (r.url.path) {
        case '/api/v1/storage':
          return http.Response(jsonEncode({'storage_list': [{'path': '/usb/', 'available': true}]}), 200);
        case '/api/v1/files/usb/':
          return http.Response(jsonEncode({
            'children': [
              {'name': 'XMAS', 'display_name': 'Xmas 2026', 'type': 'FOLDER', 'm_timestamp': 1},
            ]
          }), 200);
        case '/api/v1/files/usb/XMAS/':
          return http.Response(jsonEncode(listing), 200);
        case '/api/v1/status':
          return http.Response(jsonEncode({'printer': {'state': 'IDLE'}}), 200);
      }
      return http.Response('', r.method == 'POST' ? 204 : 404);
    });
    final session = PrusaLinkSession(
      const PrinterConfig(id: 'p', name: 'Prusa', driverId: 'prusalink', settings: {'host': '192.168.1.168'}),
      client: client,
    );
    final top = await session.listFiles();
    expect(top.single.isFolder, isTrue);
    expect(top.single.name, 'Xmas 2026');
    final inside = await session.listFiles(top.single.path);
    expect(inside[1].path, 'XMAS/RINGS-~1.BGC');
    await session.startPrint(inside[1]);
    expect(requests.where((r) => !r.contains('status')).last, 'POST /api/v1/files/usb/XMAS/RINGS-~1.BGC');
    expect(requests.where((r) => r.contains('storage')).length, 1);
    await session.dispose();
  });
}
