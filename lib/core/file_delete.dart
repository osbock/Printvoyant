// Deleting print files from a printer (spec §6.3).

import 'print_files.dart';
import 'printer_driver.dart';
import 'printer_status.dart';

/// States in which the job's file is in use and must not be deleted.
const _busyStates = {PrintState.preparing, PrintState.printing, PrintState.paused};

/// [name] without its print-file extensions: "Benchy.gcode.3mf" → "benchy".
String _stem(String name) {
  var s = name.split('/').last.toLowerCase().trim();
  for (final ext in const ['.3mf', '.bgcode', '.gcode']) {
    if (s.endsWith(ext)) s = s.substring(0, s.length - ext.length);
  }
  for (final ext in const ['.bgcode', '.gcode']) {
    if (s.endsWith(ext)) s = s.substring(0, s.length - ext.length);
  }
  return s;
}

/// Whether [file] is the one the printer is using for its current job.
/// Printers name the job differently (Klipper: the file name, PrusaLink:
/// its long name, Bambu: the plate name without extensions), so names are
/// compared without their extensions.
bool isJobFile(PrintFile file, PrinterStatus status) {
  final job = status.job;
  if (file.isFolder || job == null || !_busyStates.contains(status.state)) return false;
  final jobStem = _stem(job.fileName);
  return jobStem.isNotEmpty && (jobStem == _stem(file.name) || jobStem == _stem(file.path));
}

/// What happened when deleting several files.
class DeleteResult {
  const DeleteResult(this.deleted, this.failed);

  final List<PrintFile> deleted;

  /// Each file that wasn't deleted, with the printer's reason.
  final Map<PrintFile, String> failed;

  /// One line for the user.
  String get summary {
    String files(int n) => n == 1 ? '1 file' : '$n files';
    if (failed.isEmpty) return 'Deleted ${files(deleted.length)}';
    final reason = failed.values.first;
    if (deleted.isEmpty) {
      return failed.length == 1
          ? 'Could not delete ${failed.keys.first.name}: $reason'
          : 'Could not delete ${files(failed.length)}: $reason';
    }
    return 'Deleted ${files(deleted.length)}; ${failed.length} failed: $reason';
  }
}

/// Deletes [files] one at a time (printers take one file job at a time),
/// carrying on past failures. [progress] gets the number done so far.
Future<DeleteResult> deleteFiles(
  PrinterSession session,
  List<PrintFile> files, {
  void Function(int done)? progress,
}) async {
  final deleted = <PrintFile>[];
  final failed = <PrintFile, String>{};
  for (final f in files) {
    try {
      await session.deleteFile(f);
      deleted.add(f);
    } catch (e) {
      failed[f] = '$e'.replaceFirst('Bad state: ', '');
    }
    progress?.call(deleted.length + failed.length);
  }
  return DeleteResult(deleted, failed);
}
