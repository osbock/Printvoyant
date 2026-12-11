import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/print_files.dart';
import 'package:printvoyant/core/printer_status.dart';

ToolInfo _tool(int i, String type, int argb, {bool? loaded}) => ToolInfo(
      index: i,
      active: false,
      loaded: loaded,
      filament: FilamentInfo(type: type, colorArgb: argb),
    );

void main() {
  final tools = [
    _tool(0, 'PLA', 0xFF000000),
    _tool(1, 'PLA', 0xFFFFFFFF),
    _tool(2, 'PETG', 0xFFD81B60),
  ];

  test('matching filament: no warnings', () {
    // Slicer white vs printer white, slightly off.
    expect(filamentWarnings([const FileFilament(tool: 1, type: 'pla', colorArgb: 0xFFE2DEDB)], tools), isEmpty);
  });

  test('type, colour, missing tool', () {
    final w = filamentWarnings([
      const FileFilament(tool: 2, type: 'PLA', colorArgb: 0xFFD81B60),
      const FileFilament(tool: 0, type: 'PLA', colorArgb: 0xFFFFFFFF),
      const FileFilament(tool: 5, type: 'PLA'),
    ], tools);
    expect(w, [
      'T3: the file expects PLA, PETG is loaded.',
      'T1: the loaded colour differs from the file\'s.',
      'The file uses T6, which this printer doesn\'t have.',
    ]);
  });

  test('nothing loaded, and printers that report no tools', () {
    final empty = [const ToolInfo(index: 0, active: false, loaded: false)];
    expect(filamentWarnings([const FileFilament(tool: 0, type: 'PLA')], empty),
        ['T1: the file needs PLA, but none is loaded.']);
    expect(filamentWarnings([const FileFilament(tool: 0, type: 'PLA')], const []), isEmpty);
  });
}
