import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../core/models.dart';

/// Stores printers in a JSON file and their secrets in the platform's secure
/// storage (Android Keystore). Secrets never go into the file (spec §9).
///
/// M1 keeps this a plain file; the spec's drift/SQLite store can replace it
/// behind the same interface when history needs a database.
abstract class PrinterRepository {
  Future<List<PrinterConfig>> load();
  Future<void> save(List<PrinterConfig> printers, {PrinterConfig? changed});
  Future<void> deleteSecrets(PrinterConfig printer);
}

class FilePrinterRepository implements PrinterRepository {
  FilePrinterRepository({FlutterSecureStorage? secure, Future<Directory> Function()? dir})
      : _secure = secure ??
            // The login keychain on macOS: the data protection keychain
            // needs a keychain-access-groups entitlement, so a provisioned
            // signature, which a locally signed build doesn't have.
            const FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false)),
        _dir = dir ?? getApplicationSupportDirectory;

  final FlutterSecureStorage _secure;
  final Future<Directory> Function() _dir;

  Future<File> get _file async => File('${(await _dir()).path}/printers.json');

  String _secretKey(String printerId, String key) => 'printer.$printerId.$key';

  @override
  Future<List<PrinterConfig>> load() async {
    final f = await _file;
    if (!await f.exists()) return [];
    final data = jsonDecode(await f.readAsString()) as Map<String, Object?>;
    final out = <PrinterConfig>[];
    for (final raw in (data['printers'] as List? ?? const [])) {
      final p = PrinterConfig.fromJson(Map<String, Object?>.from(raw as Map));
      final secrets = <String, String>{};
      for (final key in (raw['secretKeys'] as List? ?? const []).cast<String>()) {
        final v = await _secure.read(key: _secretKey(p.id, key));
        if (v != null) secrets[key] = v;
      }
      out.add(p.copyWith(secrets: secrets));
    }
    return out;
  }

  @override
  Future<void> save(List<PrinterConfig> printers, {PrinterConfig? changed}) async {
    if (changed != null) {
      for (final e in changed.secrets.entries) {
        final k = _secretKey(changed.id, e.key);
        if (e.value.isEmpty) {
          await _secure.delete(key: k);
        } else {
          await _secure.write(key: k, value: e.value);
        }
      }
    }
    final f = await _file;
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent(' ').convert({
      'version': 1,
      'printers': [
        for (final p in printers)
          {
            ...p.toJson(),
            'secretKeys': [for (final e in p.secrets.entries) if (e.value.isNotEmpty) e.key],
          },
      ],
    }));
    await tmp.rename(f.path);
  }

  @override
  Future<void> deleteSecrets(PrinterConfig printer) async {
    for (final key in printer.secrets.keys) {
      await _secure.delete(key: _secretKey(printer.id, key));
    }
  }
}
