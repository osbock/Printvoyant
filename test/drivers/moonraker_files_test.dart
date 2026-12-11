import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/drivers/printer/moonraker/moonraker_files.dart';

void main() {
  final api = Uri.parse('http://192.168.1.124:7125');
  final result = ((jsonDecode(
            File('test/fixtures/moonraker/snapmaker_u1_paxx12/server_files_directory.json')
                .readAsStringSync(),
          ) as Map)['result'] as Map)
      .cast<String, Object?>();

  test('folders first without dot-folders, then newest file first', () {
    final files = filesFromDirectory(result, '', api);
    expect(files.where((f) => f.isFolder).map((f) => f.name), ['calibration_data', 'shaper_calibrate']);
    expect(files.where((f) => !f.isFolder).map((f) => f.name), [
      'snowflake.gcode',
      'snowflake_earrings.gcode',
      'base (12)_PLA_3h37m.gcode',
    ]);
  });

  test('metadata, used filaments only, thumbnails', () {
    final f = filesFromDirectory(result, '', api).firstWhere((f) => f.name == 'snowflake.gcode');
    expect(f.estimate, const Duration(seconds: 194));
    expect(f.grams, 0.51);
    expect(f.filaments.map((x) => x.tool), [1]); // tool 2, white
    expect(f.filaments.single.colorArgb, 0xFFFFFFFF);
    expect(f.filaments.single.type, 'PLA');
    expect(f.thumbnailUrl.toString(), 'http://192.168.1.124:7125/server/files/gcodes/.thumbs/snowflake-96x96.png');
    expect(f.previewUrl.toString(), 'http://192.168.1.124:7125/server/files/gcodes/.thumbs/snowflake-300x300.png');

    final base = filesFromDirectory(result, '', api).firstWhere((f) => f.name.startsWith('base'));
    expect(base.filaments.map((x) => x.tool), [0, 1, 2]);
  });

  test('paths inside a folder', () {
    final files = filesFromDirectory(result, 'xmas/2026', api);
    final f = files.firstWhere((f) => f.name == 'snowflake.gcode');
    expect(f.path, 'xmas/2026/snowflake.gcode');
    expect(f.previewUrl!.path, '/server/files/gcodes/xmas/2026/.thumbs/snowflake-300x300.png');
    expect(files.first.path, 'xmas/2026/calibration_data');
  });
}
