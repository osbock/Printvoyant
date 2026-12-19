import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../core/printer_driver.dart';
import '../core/printer_status.dart';
import '../data/printer_repository.dart';
import '../drivers/printer/registry.dart';

final printerRepositoryProvider = Provider<PrinterRepository>((ref) => FilePrinterRepository());

class PrintersNotifier extends AsyncNotifier<List<PrinterConfig>> {
  PrinterRepository get _repo => ref.read(printerRepositoryProvider);

  @override
  Future<List<PrinterConfig>> build() => _repo.load();

  Future<void> upsert(PrinterConfig printer) async {
    final list = [...(state.value ?? const <PrinterConfig>[])];
    final i = list.indexWhere((p) => p.id == printer.id);
    if (i >= 0) {
      list[i] = printer;
    } else {
      list.add(printer);
    }
    await _repo.save(list, changed: printer);
    state = AsyncData(list);
  }

  Future<void> remove(String id) async {
    final list = [...(state.value ?? const <PrinterConfig>[])];
    final removed = list.where((p) => p.id == id).toList();
    list.removeWhere((p) => p.id == id);
    await _repo.save(list);
    for (final p in removed) {
      await _repo.deleteSecrets(p);
    }
    state = AsyncData(list);
  }
}

final printersProvider =
    AsyncNotifierProvider<PrintersNotifier, List<PrinterConfig>>(PrintersNotifier.new);

/// One printer's config; null if it was deleted.
final printerConfigProvider = Provider.autoDispose.family<PrinterConfig?, String>((ref, id) {
  return ref.watch(printersProvider.select(
      (a) => a.value?.where((p) => p.id == id).firstOrNull));
});

/// A live session per printer, kept while anything shows it. Recreated when
/// that printer's settings change.
final sessionProvider = Provider.autoDispose.family<PrinterSession?, String>((ref, id) {
  final config = ref.watch(printerConfigProvider(id));
  if (config == null) return null;
  final driver = driverById(config.driverId);
  if (driver == null) return null;
  final session = driver.connect(config);
  ref.onDispose(session.dispose);
  return session;
});

final statusProvider = StreamProvider.autoDispose.family<PrinterStatus, String>((ref, id) async* {
  final session = ref.watch(sessionProvider(id));
  if (session == null) return;
  yield session.current;
  yield* session.status;
});

/// Cameras the printer itself reports (Moonraker's webcam list, Bambu's
/// chamber camera), hidden ones included.
final printerCamerasProvider =
    FutureProvider.autoDispose.family<List<CameraConfig>, String>((ref, id) async {
  final session = ref.watch(sessionProvider(id));
  if (session == null) return const [];
  // Ask again when the printer comes online: a lookup made while it was
  // unreachable (asleep, or macOS still asking for Local Network access)
  // finds nothing, and would otherwise stay empty. Not when it goes
  // offline: the cameras found stay listed until it is back.
  ref.listen(
    statusProvider(id).select((s) => s.value?.connection == PrinterConnection.online),
    (wasOnline, isOnline) {
      if (isOnline && wasOnline == false) ref.invalidateSelf();
    },
  );
  return session.discoverCameras();
});

/// Cameras the printer reports plus the ones the user added.
final camerasProvider =
    FutureProvider.autoDispose.family<List<CameraConfig>, String>((ref, id) async {
  final config = ref.watch(printerConfigProvider(id));
  if (ref.watch(sessionProvider(id)) == null || config == null) return const [];
  final found = await ref.watch(printerCamerasProvider(id).future);
  final hidden = config.hiddenCameras;
  return [
    // A camera the user added for the same stream replaces the printer's
    // entry: Moonraker lists an IP camera without its login, so the user
    // adds it again with one, and it would otherwise show twice.
    for (final f in found)
      if (!hidden.contains(f.id) && !await _anySameStream(config.cameras, f.url)) f,
    // User cameras get their login from the printer's secure storage.
    for (final c in config.cameras)
      (c.username ?? '').isEmpty
          ? c
          : c.withSecrets({
              'user': c.username!,
              if (config.secrets[c.passwordKey] != null) 'password': config.secrets[c.passwordKey]!,
            }),
  ];
});

Future<bool> _anySameStream(List<CameraConfig> cameras, Uri url) async {
  for (final c in cameras) {
    if (await sameStreamResolved(c.url, url)) return true;
  }
  return false;
}

/// [sameStream], also when one names the camera by its `.local` name and
/// the other by its address (Moonraker lists `wyze-guy.local`, the user
/// typed the IP). Names that don't resolve only match themselves.
Future<bool> sameStreamResolved(Uri a, Uri b, {Future<String> Function(String host)? resolve}) async {
  if (sameStream(a, b)) return true;
  if (!sameStream(a.replace(host: 'x'), b.replace(host: 'x'))) return false;
  final r = resolve ?? _resolveHost;
  return await r(a.host) == await r(b.host);
}

final _resolved = <String, Future<String>>{};

/// The IPv4 address of a `.local` name, looked up once; other hosts as
/// they are (lowercased). Failures stay unresolved for this run.
Future<String> _resolveHost(String host) {
  final h = host.toLowerCase();
  if (!h.endsWith('.local')) return Future.value(h);
  return _resolved[h] ??= InternetAddress.lookup(h, type: InternetAddressType.IPv4)
      .timeout(const Duration(seconds: 3))
      .then((found) => found.isEmpty ? h : found.first.address, onError: (Object _) => h);
}

/// Whether two camera addresses name the same stream: scheme, host, port
/// and path, ignoring any login in the address and the host's case.
bool sameStream(Uri a, Uri b) =>
    a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
    a.host.toLowerCase() == b.host.toLowerCase() &&
    _port(a) == _port(b) &&
    (a.path.isEmpty ? '/' : a.path) == (b.path.isEmpty ? '/' : b.path) &&
    a.query == b.query;

int _port(Uri u) => u.hasPort
    ? u.port
    : switch (u.scheme.toLowerCase()) {
        'rtsp' => 554,
        'rtsps' => 322,
        _ => u.port,
      };
