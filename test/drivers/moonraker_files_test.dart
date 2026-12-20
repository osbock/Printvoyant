import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/print_files.dart';
import 'package:printvoyant/drivers/printer/moonraker/moonraker_files.dart';

void main() {
  final api = Uri.parse('http://192.168.1.124:7125');
  final result =
      ((jsonDecode(
                File(
                  'test/fixtures/moonraker/snapmaker_u1_paxx12/server_files_directory.json',
                ).readAsStringSync(),
              ) as Map)['result']
              as Map)
          .cast<String, Object?>();

  test('folders first without dot-folders, then newest file first', () {
    final files = filesFromDirectory(result, '', api);
    expect(files.where((f) => f.isFolder).map((f) => f.name), [
      'calibration_data',
      'shaper_calibrate',
    ]);
    expect(files.where((f) => !f.isFolder).map((f) => f.name), [
      'snowflake.gcode',
      'snowflake_earrings.gcode',
      'base (12)_PLA_3h37m.gcode',
    ]);
  });

  test('metadata, used filaments only, thumbnails', () {
    final f = filesFromDirectory(
      result,
      '',
      api,
    ).firstWhere((f) => f.name == 'snowflake.gcode');
    expect(f.estimate, const Duration(seconds: 194));
    expect(f.grams, 0.51);
    expect(f.filaments.map((x) => x.tool), [1]); // tool 2, white
    expect(f.filaments.single.colorArgb, 0xFFFFFFFF);
    expect(f.filaments.single.type, 'PLA');
    expect(
      f.thumbnailUrl.toString(),
      'http://192.168.1.124:7125/server/files/gcodes/.thumbs/snowflake-96x96.png',
    );
    expect(
      f.previewUrl.toString(),
      'http://192.168.1.124:7125/server/files/gcodes/.thumbs/snowflake-300x300.png',
    );

    final base = filesFromDirectory(
      result,
      '',
      api,
    ).firstWhere((f) => f.name.startsWith('base'));
    expect(base.filaments.map((x) => x.tool), [0, 1, 2]);
  });

  test('paths inside a folder', () {
    final files = filesFromDirectory(result, 'xmas/2026', api);
    final f = files.firstWhere((f) => f.name == 'snowflake.gcode');
    expect(f.path, 'xmas/2026/snowflake.gcode');
    expect(
      f.previewUrl!.path,
      '/server/files/gcodes/xmas/2026/.thumbs/snowflake-300x300.png',
    );
    expect(files.first.path, 'xmas/2026/calibration_data');
  });

  test('U1 start: as the screen sends it, with a toolhead per filament', () {
    // Captured from the U1's screen starting a print (PANEL_SPEC §6.2).
    final screen = jsonDecode(
      '{"type":"gcode","path":"treecake_thin_x70.gcode","print_plate":0,'
      '"options":{"map_table":[[0,0],[1,1],[2,2],[3,3],[4,0],[5,0],[6,0],'
      '[7,0],[8,0],[9,0],[10,0],[11,0],[12,0],[13,0],[14,0],[15,0],[16,0],'
      '[17,0],[18,0],[19,0],[20,0],[21,0],[22,0],[23,0],[24,0],[25,0],'
      '[26,0],[27,0],[28,0],[29,0],[30,0],[31,0]],"bed_level":1,'
      '"time_lapse_camera":0,"flow_calibrate":0,'
      '"flow_calibrate_extruders":[],"end_unload_filament":[0,0,0,0]}}',
    );
    expect(
      jsonDecode(
        jsonEncode(
          startLocalPrintParams(
            'treecake_thin_x70.gcode',
            const StartOptions(),
          ),
        ),
      ),
      screen,
    );
    final mapped = startLocalPrintParams(
      'a/b.gcode',
      const StartOptions(
        toolMap: {1: 3, 3: 1},
        bedLeveling: false,
        timelapse: true,
      ),
    );
    final options = mapped['options'] as Map;
    expect((options['map_table'] as List).take(5), [
      [0, 0],
      [1, 3],
      [2, 2],
      [3, 1],
      [4, 0],
    ]);
    expect(options['bed_level'], 0);
    expect(options['time_lapse_camera'], 1);
    expect(mapped['path'], 'a/b.gcode');
  });
}
