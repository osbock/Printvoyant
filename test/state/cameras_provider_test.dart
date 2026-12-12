import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/core/print_files.dart';
import 'package:printvoyant/core/printer_driver.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/state/providers.dart';

/// A session whose camera lookup answers only while "online", like a
/// printer that asks the printer itself (Moonraker).
class _FakeSession implements PrinterSession {
  final _status = StreamController<PrinterStatus>.broadcast();
  PrinterStatus _current = const PrinterStatus(connection: PrinterConnection.connecting);
  int lookups = 0;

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
    return [CameraConfig(id: 'cam', name: 'Camera', kind: CameraKind.mjpeg, url: Uri.parse('http://p/cam'))];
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
  Future<List<PrintFile>> listFiles([String folder = '']) async => const [];
  @override
  Future<PrintFile> fileDetails(PrintFile file) async => file;
  @override
  Future<void> startPrint(PrintFile file) async {}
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
}
