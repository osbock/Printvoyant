import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/core/print_files.dart';
import 'package:printvoyant/core/printer_driver.dart';
import 'package:printvoyant/drivers/printer/prusalink/prusalink_driver.dart';

void main() {
  test('pause, resume and cancel go to the current job', () async {
    final sent = <String>[];
    final client = MockClient((r) async {
      if (r.method != 'GET') {
        sent.add('${r.method} ${r.url.path} ${r.headers['X-Api-Key']}');
        return http.Response('', 204);
      }
      return switch (r.url.path) {
        '/api/v1/status' => http.Response(
          jsonEncode({
            'printer': {'state': 'PRINTING'},
            'job': {'id': 42, 'progress': 10},
          }),
          200,
        ),
        '/api/v1/job' => http.Response(
          jsonEncode({'id': 42, 'state': 'PRINTING', 'progress': 10}),
          200,
        ),
        _ => http.Response('', 404),
      };
    });
    final session = PrusaLinkSession(
      const PrinterConfig(
        id: 'p',
        name: 'Prusa',
        driverId: 'prusalink',
        settings: {'host': '10.0.0.5'},
        secrets: {'apiKey': 'k'},
      ),
      client: client,
    );
    await session.status.first;
    await session.send(JobCommand.pause);
    await session.send(JobCommand.resume);
    await session.send(JobCommand.cancel);
    expect(sent, [
      'PUT /api/v1/job/42/pause k',
      'PUT /api/v1/job/42/resume k',
      'DELETE /api/v1/job/42 k',
    ]);
    await session.dispose();
  });

  test('a refused command gives a clear message', () async {
    final client = MockClient((r) async {
      if (r.method != 'GET') return http.Response('', 409);
      return r.url.path == '/api/v1/status'
          ? http.Response(
              jsonEncode({
                'printer': {'state': 'PRINTING'},
                'job': {'id': 7},
              }),
              200,
            )
          : http.Response(jsonEncode({'id': 7}), 200);
    });
    final session = PrusaLinkSession(
      const PrinterConfig(
        id: 'p',
        name: 'Prusa',
        driverId: 'prusalink',
        settings: {'host': '10.0.0.5'},
      ),
      client: client,
    );
    await session.status.first;
    await expectLater(
      session.send(JobCommand.resume),
      throwsA(predicate((e) => '$e'.contains('refused'))),
    );
    await session.dispose();
  });

  test('delete goes to the file on the storage, and 409 says why', () async {
    final sent = <String>[];
    final client = MockClient((r) async {
      if (r.url.path == '/api/v1/storage') {
        return http.Response(jsonEncode({'storage_list': [{'path': '/usb/', 'available': true}]}), 200);
      }
      if (r.method == 'DELETE') {
        sent.add('${r.method} ${r.url.path}');
        return r.url.path.contains('busy') ? http.Response('', 409) : http.Response('', 204);
      }
      return http.Response(jsonEncode({'printer': {'state': 'IDLE'}}), 200);
    });
    final session = PrusaLinkSession(
      const PrinterConfig(id: 'p', name: 'Prusa', driverId: 'prusalink', settings: {'host': '10.0.0.5'}),
      client: client,
    );
    await session.status.first;
    await session.deleteFile(const PrintFile(path: 'parts/my box.bgcode', name: 'my box.bgcode'));
    expect(sent, ['DELETE /api/v1/files/usb/parts/my%20box.bgcode']);
    await expectLater(
      session.deleteFile(const PrintFile(path: 'busy.bgcode', name: 'busy.bgcode')),
      throwsA(predicate((e) => '$e'.contains('using this file'))),
    );
    await session.dispose();
  });
}
