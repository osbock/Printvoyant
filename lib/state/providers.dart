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

/// Cameras the printer reports plus the ones the user added.
final camerasProvider =
    FutureProvider.autoDispose.family<List<CameraConfig>, String>((ref, id) async {
  final session = ref.watch(sessionProvider(id));
  final config = ref.watch(printerConfigProvider(id));
  if (session == null || config == null) return const [];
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
  final found = await session.discoverCameras();
  return [
    ...found,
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
