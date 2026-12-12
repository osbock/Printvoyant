import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/file_delete.dart';
import 'package:printvoyant/core/print_files.dart';
import 'package:printvoyant/core/printer_driver.dart';
import 'package:printvoyant/core/printer_status.dart';

PrinterStatus _printing(String jobName, [PrintState state = PrintState.printing]) => PrinterStatus(
      connection: PrinterConnection.online,
      state: state,
      job: JobInfo(fileName: jobName),
    );

PrintFile _file(String path) => PrintFile(path: path, name: path.split('/').last);

class _FakeSession extends Fake implements PrinterSession {
  _FakeSession(this.refuse);
  final Set<String> refuse;
  final deleted = <String>[];

  @override
  Future<void> deleteFile(PrintFile file) async {
    if (refuse.contains(file.path)) throw StateError('The printer refused: not possible in its current state');
    deleted.add(file.path);
  }
}

void main() {
  group('isJobFile', () {
    test('Bambu names the job without extensions', () {
      final s = _printing('35mm_paint_holder-v2');
      expect(isJobFile(_file('35mm_paint_holder-v2.gcode.3mf'), s), isTrue);
      expect(isJobFile(_file('35mm paint holder.gcode.3mf'), s), isFalse);
    });

    test('Klipper names the job by file name, in a folder too', () {
      expect(isJobFile(_file('parts/Benchy.gcode'), _printing('Benchy.gcode')), isTrue);
    });

    test('case and .bgcode do not matter', () {
      expect(isJobFile(_file('BOX_0.2mm_PLA.bgcode'), _printing('box_0.2mm_pla.bgcode', PrintState.paused)), isTrue);
    });

    test('only while the job is running', () {
      expect(isJobFile(_file('Benchy.gcode'), _printing('Benchy.gcode', PrintState.finished)), isFalse);
      expect(isJobFile(_file('Benchy.gcode'), const PrinterStatus.connecting()), isFalse);
    });

    test('never a folder', () {
      const folder = PrintFile(path: 'Benchy', name: 'Benchy', isFolder: true);
      expect(isJobFile(folder, _printing('Benchy')), isFalse);
    });
  });

  group('deleteFiles', () {
    test('carries on past a failure and counts progress', () async {
      final session = _FakeSession({'b.gcode'});
      final seen = <int>[];
      final r = await deleteFiles(session, [_file('a.gcode'), _file('b.gcode'), _file('c.gcode')], progress: seen.add);
      expect(session.deleted, ['a.gcode', 'c.gcode']);
      expect(seen, [1, 2, 3]);
      expect(r.summary, 'Deleted 2 files; 1 failed: The printer refused: not possible in its current state');
    });

    test('summaries', () {
      expect(DeleteResult([_file('a')], const {}).summary, 'Deleted 1 file');
      expect(DeleteResult(const [], {_file('a.gcode'): 'gone'}).summary, 'Could not delete a.gcode: gone');
      expect(DeleteResult(const [], {_file('a'): 'x', _file('b'): 'x'}).summary, 'Could not delete 2 files: x');
    });
  });
}
