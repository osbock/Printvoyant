import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:printvoyant/core/models.dart';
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
}
