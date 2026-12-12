import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/print_files.dart';
import 'package:printvoyant/drivers/printer/bambu/bambu_3mf.dart';
import 'package:printvoyant/drivers/printer/bambu/bambu_files.dart';
import 'package:printvoyant/drivers/printer/bambu/bambu_ftps.dart';

void main() {
  final now = DateTime(2026, 12, 11, 18);
  // The A1 mini's top folder, as listed on 2026-12-11.
  final root = [
    'drw-rw-rw-   1 root  root         0 Jan 01 1980 logger',
    'drw-rw-rw-   1 root  root         0 Jan 01 1980 timelapse',
    'drw-rw-rw-   1 root  root         0 Jun 29 2024 cache',
    'drw-rw-rw-   1 root  root         0 Feb 19 2024 model',
    '-rw-rw-rw-   1 root  root    152700 Nov 28 10:56 a1test.gcode.3mf',
    'drw-rw-rw-   1 root  root         0 Jul 20 2024 System Volume Information',
    '-rw-rw-rw-   1 root  root        16 Dec 11 17:37 verify_job',
    '-rw-rw-rw-   1 root  root    120260 Dec 11 17:37 ornament_striped.gcode.3mf',
    // X1C style, empty file
    '-rw-r--r--    1 1002     1002            0 Aug 22 16:16 failed_upload.gcode.3mf',
  ].map((l) => FtpEntry.parse(l, now: now)!).toList();

  test('system folders and other files hidden, newest first', () {
    final files = filesFromFtpListing(root, '');
    expect(files.map((f) => f.name), ['cache', 'model', 'ornament_striped.gcode.3mf', 'a1test.gcode.3mf']);
    final inCache = filesFromFtpListing(
      [FtpEntry.parse('-rw-rw-rw-   1 root  root   2220836 Mar 25 2026 Pen body.3mf', now: now)!],
      'cache',
    );
    expect(inCache.single.path, 'cache/Pen body.3mf');
  });

  test('details: plate filaments become tools by project index', () {
    final info = Bambu3mfFront()
      ..filamentIds = [0, 2]
      ..filamentColors = ['#5A657B', '#D81B60']
      ..filamentTypes = ['PLA', 'PETG', 'PLA']
      ..estimate = const Duration(minutes: 10);
    final f = withFrontDetails(const PrintFile(path: 'x.gcode.3mf', name: 'x.gcode.3mf'), info);
    expect(f.filaments.map((x) => (x.tool, x.type, x.colorArgb)), [(0, 'PLA', 0xFF5A657B), (2, 'PLA', 0xFFD81B60)]);
    expect(f.estimate, const Duration(minutes: 10));
  });

  test('start commands', () {
    final p = startCommand(
      const PrintFile(path: 'cache/Pen body.gcode.3mf', name: 'Pen body.gcode.3mf'),
      useAms: true,
      projectFilaments: 3,
      sequenceId: '12',
    )['print'] as Map;
    expect(p['command'], 'project_file');
    expect(p['url'], 'file:///sdcard/cache/Pen body.gcode.3mf');
    expect(p['file'], 'Pen body.gcode.3mf');
    expect(p['subtask_name'], 'Pen body');
    expect(p['ams_mapping'], [0, 1, 2]);
    expect(p['use_ams'], isTrue);
    expect(p.containsKey('md5'), isFalse);

    final g = startCommand(const PrintFile(path: 'cache/a.gcode', name: 'a.gcode'),
        useAms: false, projectFilaments: 1, sequenceId: '13')['print'] as Map;
    expect(g, {'command': 'gcode_file', 'param': '/sdcard/cache/a.gcode', 'sequence_id': '13'});
  });
}
