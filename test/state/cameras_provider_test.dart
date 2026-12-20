import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/core/print_files.dart';
import 'package:printvoyant/core/printer_control.dart';
import 'package:printvoyant/core/printer_driver.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/state/providers.dart';

/// A session whose camera lookup answers only while "online", like a
/// printer that asks the printer itself (Moonraker).
class _FakeSession implements PrinterSession {
  final _status = StreamController<PrinterStatus>.broadcast();
  PrinterStatus _current = const PrinterStatus(connection: PrinterConnection.connecting);
  int lookups = 0;
  List<CameraConfig> reported = [
    CameraConfig(id: 'cam', name: 'Camera', kind: CameraKind.mjpeg, url: Uri.parse('http://p/cam')),
  ];

  void go(PrinterConnection c) {
    _current = PrinterStatus(connection: c);
    _status.add(_current);
  }

  @override
  Stream<PrinterStatus> get status => _status.stream;
  @override
  PrinterStatus get current => _current;

  @override
  Future<List<CameraConfig>> discoverCameras() async {
    lookups++;
    if (_current.connection != PrinterConnection.online) return const [];
    return reported;
  }

  @override
  Set<Capability> get capabilities => const {};
  @override
  Map<String, Object?> get learnedSettings => const {};
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  Future<void> send(JobCommand command) async {}
  @override
  Future<void> control(ControlCommand command) async {}
  @override
  Future<List<PrintFile>> listFiles([String folder = '']) async => const [];
  @override
  Future<PrintFile> fileDetails(PrintFile file) async => file;
  @override
  Future<void> startPrint(PrintFile file, {StartOptions? options}) async {}
  @override
  Future<void> deleteFile(PrintFile file) async {}
  @override
  Future<void> dispose() async => _status.close();
}

void main() {
  test('cameras are looked up again on coming online, not on going offline', () async {
    final session = _FakeSession();
    const config = PrinterConfig(id: 'p', name: 'P', driverId: 'fake');
    final container = ProviderContainer(overrides: [
      sessionProvider('p').overrideWithValue(session),
      printerConfigProvider('p').overrideWithValue(config),
    ]);
    addTearDown(container.dispose);
    container.listen(statusProvider('p'), (_, _) {});
    final sub = container.listen(camerasProvider('p'), (_, _) {});
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    expect(await container.read(camerasProvider('p').future), isEmpty); // still connecting
    expect(session.lookups, 1);

    session.go(PrinterConnection.online);
    await settle();
    expect((await container.read(camerasProvider('p').future)).map((c) => c.id), ['cam']);
    expect(session.lookups, 2);

    session.go(PrinterConnection.offline);
    await settle();
    expect(session.lookups, 2, reason: 'no lookup on going offline');
    expect(sub.read().value?.map((c) => c.id), ['cam'], reason: 'cameras kept while offline');

    session.go(PrinterConnection.online);
    await settle();
    await container.read(camerasProvider('p').future);
    expect(session.lookups, 3);
  });

  test('a camera the user added replaces the printer\'s entry for the same stream', () async {
    final session = _FakeSession()
      ..go(PrinterConnection.online)
      ..reported = [
        CameraConfig(
            id: 'printer:ipcam',
            name: 'IP camera',
            kind: CameraKind.rtsp,
            url: Uri.parse('rtsp://192.0.2.7/live'),
            fromPrinter: true),
        CameraConfig(
            id: 'printer:case', name: 'Case', kind: CameraKind.mjpeg, url: Uri.parse('http://p/cam')),
      ];
    final config = PrinterConfig(id: 'p', name: 'P', driverId: 'fake', cameras: [
      CameraConfig(
          id: 'mine',
          name: 'Mine',
          kind: CameraKind.rtsp,
          url: Uri.parse('rtsp://192.0.2.7:554/live'),
          username: 'me'),
    ], secrets: const {'camera.mine.password': 'pw'});
    final container = ProviderContainer(overrides: [
      sessionProvider('p').overrideWithValue(session),
      printerConfigProvider('p').overrideWithValue(config),
    ]);
    addTearDown(container.dispose);
    final cams = await container.read(camerasProvider('p').future);
    expect(cams.map((c) => c.id), ['printer:case', 'mine']);
    expect(cams.last.secrets, {'user': 'me', 'password': 'pw'});
  });

  test('sameStream ignores login, host case and default ports', () {
    expect(sameStream(Uri.parse('rtsp://u:p@CAM.local/s'), Uri.parse('rtsp://cam.local:554/s')), isTrue);
    expect(sameStream(Uri.parse('rtsp://cam/s1'), Uri.parse('rtsp://cam/s2')), isFalse);
    expect(sameStream(Uri.parse('rtsp://cam:8554/s'), Uri.parse('rtsp://cam/s')), isFalse);
  });

  test('cameras the user switched off are not shown', () async {
    final session = _FakeSession()..go(PrinterConnection.online);
    const config = PrinterConfig(id: 'p', name: 'P', driverId: 'fake', settings: {
      'hiddenCameras': ['cam'],
    });
    final container = ProviderContainer(overrides: [
      sessionProvider('p').overrideWithValue(session),
      printerConfigProvider('p').overrideWithValue(config),
    ]);
    addTearDown(container.dispose);
    expect(await container.read(camerasProvider('p').future), isEmpty);
    expect((await container.read(printerCamerasProvider('p').future)).map((c) => c.id), ['cam']);
  });

  test('sameStreamResolved matches a .local name to its address', () async {
    Future<String> resolve(String h) async => h == 'wyze.local' ? '192.0.2.9' : h;
    expect(
        await sameStreamResolved(
            Uri.parse('rtsp://192.0.2.9:554/ch0'), Uri.parse('rtsp://wyze.local:554/ch0'),
            resolve: resolve),
        isTrue);
    expect(
        await sameStreamResolved(
            Uri.parse('rtsp://192.0.2.8/ch0'), Uri.parse('rtsp://wyze.local/ch0'),
            resolve: resolve),
        isFalse);
    expect(
        await sameStreamResolved(
            Uri.parse('rtsp://192.0.2.9/ch1'), Uri.parse('rtsp://wyze.local/ch0'),
            resolve: resolve),
        isFalse);
  });
}
