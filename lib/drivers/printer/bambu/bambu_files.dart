import 'dart:async';

import '../../../core/colors.dart';
import '../../../core/print_files.dart';
import 'bambu_3mf.dart';
import 'bambu_ftps.dart';
import 'native_ftps.dart';

/// Files on a Bambu printer's SD card over FTPS (spec §6.3).
///
/// One FTP job at a time (the A1 mini has a single passive port), with the
/// details of each file read once and kept.
class BambuFiles {
  BambuFiles({required this.host, required this.accessCode, required this.pin});

  final String host;
  final String accessCode;
  final String? Function() pin;

  BambuFtps? _ftp;

  /// Set once the server turned out to need TLS session reuse (X1C).
  NativeFtps? _native;
  Future<void> _queue = Future.value();
  final _details = <String, Future<PrintFile>>{};

  /// Folders the printer keeps for itself.
  static const _systemFolders = {
    'logger',
    'corelogger',
    'image',
    'recorder',
    'ipcam',
    'timelapse',
    'System Volume Information',
    'verify_job',
    'certificate',
  };

  static bool isPrintFile(String name) {
    final n = name.toLowerCase();
    return n.endsWith('.3mf') || n.endsWith('.gcode');
  }

  Future<T> _serial<T>(Future<T> Function(BambuFtps ftp) f) {
    final run = _queue.then((_) async {
      var ftp = _ftp;
      if (ftp == null || !ftp.isOpen) {
        ftp = _ftp = await BambuFtps.connect(host, accessCode: accessCode, pin: pin());
      }
      try {
        return await f(ftp);
      } catch (_) {
        // A failed transfer may leave the connection in any state.
        unawaited(ftp.close());
        _ftp = null;
        rethrow;
      }
    });
    _queue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<List<PrintFile>> list(String folder) => _serial((ftp) async {
        final native = _nativeFor(ftp);
        final entries = native != null ? await native.list(folder) : await ftp.list(folder);
        return filesFromFtpListing(entries, folder);
      });

  /// The native client when [ftp]'s server needs session reuse.
  NativeFtps? _nativeFor(BambuFtps ftp) {
    if (_native != null) return _native;
    if (!ftp.needsSessionReuse) return null;
    if (!NativeFtps.available) {
      throw StateError("This printer's file server needs a feature only the phone apps have");
    }
    return _native = NativeFtps(host: host, accessCode: accessCode, pin: pin());
  }

  /// Reads the front of the file (image, filaments, time); once per file
  /// version.
  Future<PrintFile> details(PrintFile file) {
    if (file.isFolder) return Future.value(file);
    final key = '${file.path}|${file.size}|${file.modified}';
    final cached = _details[key];
    if (cached != null) return cached;
    final f = _serial((ftp) async {
      final is3mf = file.path.toLowerCase().endsWith('.3mf');
      final enough = is3mf ? enoughOf3mf : enoughOfGcode;
      final native = _nativeFor(ftp);
      final front = native != null
          ? await native.read(file.path, enough: enough)
          : await ftp.read(file.path, enough: enough);
      final info = is3mf ? parse3mfFront(front) : parseGcodeHeader(front);
      return withFrontDetails(file, info);
    });
    _details[key] = f;
    f.ignore();
    f.catchError((Object _) {
      _details.remove(key); // try again next time
      return file;
    });
    return f;
  }

  /// Deletes [file]. DELE needs no data connection, so this works over
  /// Dart's FTPS on every model, the X1C included.
  Future<void> delete(PrintFile file) {
    if (file.isFolder) return Future.error(StateError('Folders can\'t be deleted from here'));
    return _serial((ftp) async {
      await ftp.delete(file.path);
      _details.removeWhere((key, _) => key.startsWith('${file.path}|'));
    });
  }

  Future<void> close() async {
    await _ftp?.close();
    _ftp = null;
  }
}

/// LIST entries → folders (by name, without the printer's own) and print
/// files (newest first).
List<PrintFile> filesFromFtpListing(List<FtpEntry> entries, String folder) {
  String pathOf(String name) => folder.isEmpty ? name : '$folder/$name';
  final dirs = <PrintFile>[
    for (final e in entries)
      if (e.isDir && !(folder.isEmpty && BambuFiles._systemFolders.contains(e.name)) && !e.name.startsWith('.'))
        PrintFile(path: pathOf(e.name), name: e.name, isFolder: true, modified: e.modified),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final files = <PrintFile>[
    for (final e in entries)
      // Empty files (the X1C has some, perhaps failed uploads) can't print.
      if (!e.isDir && BambuFiles.isPrintFile(e.name) && e.size != 0)
        PrintFile(path: pathOf(e.name), name: e.name, size: e.size, modified: e.modified),
  ]..sort((a, b) => (b.modified ?? DateTime(0)).compareTo(a.modified ?? DateTime(0)));
  return [...dirs, ...files];
}

/// The project filaments the plate uses become FileFilaments whose tool is
/// the project filament index: the AMS slot it goes to unless remapped.
PrintFile withFrontDetails(PrintFile file, Bambu3mfFront info) => file.withDetails(
      estimate: info.estimate,
      grams: info.grams,
      layers: info.layers,
      height: info.height,
      image: info.image,
      filaments: [
        for (var k = 0; k < info.filamentIds.length; k++)
          FileFilament(
            tool: info.filamentIds[k],
            type: info.filamentIds[k] < info.filamentTypes.length ? info.filamentTypes[info.filamentIds[k]] : null,
            colorArgb: k < info.filamentColors.length ? rgbaToArgb(info.filamentColors[k]) : null,
          ),
      ],
    );

/// The MQTT command that prints [file] from the SD card. A `.3mf` goes
/// through `project_file` (plate 1, project filament n → AMS slot n, as
/// printer-tools does); a plain `.gcode` through `gcode_file`.
Map<String, Object?> startCommand(
  PrintFile file, {
  required bool useAms,
  required int projectFilaments,
  required String sequenceId,
}) {
  final path = file.path.startsWith('/') ? file.path.substring(1) : file.path;
  if (!path.toLowerCase().endsWith('.3mf')) {
    return {
      'print': {'command': 'gcode_file', 'param': '/sdcard/$path', 'sequence_id': sequenceId},
    };
  }
  final name = path.split('/').last;
  var job = name.replaceFirst(RegExp(r'\.3mf$', caseSensitive: false), '');
  job = job.replaceFirst(RegExp(r'\.gcode$', caseSensitive: false), '');
  return {
    'print': {
      'command': 'project_file',
      'param': 'Metadata/plate_1.gcode',
      'url': 'file:///sdcard/$path',
      'file': name,
      'subtask_name': job,
      'project_id': '0',
      'profile_id': '0',
      'task_id': '0',
      'subtask_id': '0',
      'bed_type': 'auto',
      'bed_leveling': true,
      'flow_cali': false,
      'vibration_cali': true,
      'layer_inspect': false,
      'timelapse': false,
      'use_ams': useAms,
      'ams_mapping': useAms ? [for (var i = 0; i < projectFilaments; i++) i] : <int>[],
      'sequence_id': sequenceId,
    },
  };
}
