import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/core/print_files.dart';
import 'package:printvoyant/core/printer_driver.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/features/panel/panel_app.dart';
import 'package:printvoyant/features/panel/panel_start_page.dart';
import 'package:printvoyant/state/providers.dart';

class _Session extends Fake implements PrinterSession {
  _Session({this.options = true, this.refuse});
  final bool options;
  final String? refuse;
  final started = <(PrintFile, StartOptions?)>[];
  final deleted = <PrintFile>[];
  final listed = <String>[];

  @override
  Set<Capability> get capabilities => {
    Capability.files,
    Capability.startPrint,
    Capability.deleteFiles,
    if (options) Capability.printOptions,
  };

  @override
  Map<String, String> get imageHeaders => const {};

  @override
  Future<List<PrintFile>> listFiles([String folder = '']) async {
    listed.add(folder);
    return [
      if (folder.isEmpty)
        const PrintFile(path: 'xmas', name: 'xmas', isFolder: true),
      if (folder.isEmpty) _star,
      if (folder.isEmpty)
        const PrintFile(path: 'links.gcode', name: 'gold_links.gcode'),
      if (folder == 'xmas')
        const PrintFile(path: 'xmas/tree.gcode', name: 'tree.gcode'),
    ];
  }

  @override
  Future<void> startPrint(PrintFile file, {StartOptions? options}) async {
    if (refuse != null) throw StateError(refuse!);
    started.add((file, options));
  }

  @override
  Future<void> deleteFile(PrintFile file) async => deleted.add(file);
}

const _star = PrintFile(
  path: 'star_x12.gcode',
  name: 'star_x12.gcode',
  estimate: Duration(minutes: 20),
  filaments: [
    FileFilament(tool: 1, type: 'PLA', colorArgb: 0xFFFFFFFF, grams: 4.1),
    FileFilament(tool: 3, type: 'PLA', colorArgb: 0xFFF5C518, grams: 1.5),
  ],
);

ToolInfo _tool(int i, int argb, {String type = 'PLA'}) => ToolInfo(
  index: i,
  active: i == 0,
  loaded: true,
  filament: FilamentInfo(type: type, colorArgb: argb),
);

PrinterStatus _status({PrintState state = PrintState.idle}) => PrinterStatus(
  connection: PrinterConnection.online,
  state: state,
  tools: [
    _tool(0, 0xFF1E88E5),
    _tool(1, 0xFFFFFFFF),
    _tool(2, 0xFFE53935, type: 'PETG'),
    _tool(3, 0xFFF5C518),
  ],
);

Future<void> _pump(
  WidgetTester tester,
  _Session session, {
  PrinterStatus? status,
  bool controls = true,
  Size size = const Size(1280, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        printerConfigProvider.overrideWith(
          (ref, id) => PrinterConfig(
            id: 'u1',
            name: 'U1',
            driverId: 'moonraker',
            settings: {'host': 'printer.example', 'controls': controls},
          ),
        ),
        sessionProvider.overrideWith((ref, id) => session),
        statusProvider.overrideWith(
          (ref, id) => Stream.value(status ?? _status()),
        ),
      ],
      child: MaterialApp(
        theme: panelDarkTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => unawaited(
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PanelStartPage(printerId: 'u1'),
                  ),
                ),
              ),
              child: const Text('open start'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.tap(find.text('open start'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('grid, filaments, a toolhead changed, then Print', (
    tester,
  ) async {
    final session = _Session();
    await _pump(tester, session);
    expect(find.text('star_x12'), findsOneWidget);
    expect(find.text('gold_links'), findsOneWidget);
    expect(find.text('20m'), findsOneWidget);

    await tester.tap(find.text('star_x12'));
    await tester.pumpAndSettle();
    expect(find.text('Filament setup'), findsOneWidget);
    expect(find.text('PLA   4.1 g'), findsOneWidget);
    expect(find.text('PLA   1.5 g'), findsOneWidget);
    // Toolhead 3 has PETG: the file's PLA on it is flagged.
    await tester.tap(find.text('PLA   1.5 g'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PETG'));
    await tester.pumpAndSettle();
    expect(find.textContaining('expects PLA, PETG is loaded'), findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Heated bed leveling'), findsOneWidget);
    // Not before the plate is said to be clear.
    await tester.tap(find.text('Print'));
    await tester.pump();
    expect(session.started, isEmpty);
    await tester.tap(find.text('Time-lapse'));
    await tester.tap(find.text('The plate is clear'));
    await tester.pump();
    await tester.tap(find.text('Print'));
    await tester.pumpAndSettle();

    final (file, options) = session.started.single;
    expect(file.path, 'star_x12.gcode');
    expect(options!.toolMap, {1: 1, 3: 2});
    expect(options.bedLeveling, isTrue);
    expect(options.timelapse, isTrue);
    // Back where Start was opened from.
    expect(find.text('open start'), findsOneWidget);
  });

  testWidgets('folders open; printers without options just print', (
    tester,
  ) async {
    final session = _Session(options: false);
    await _pump(tester, session);
    await tester.tap(find.text('xmas'));
    await tester.pumpAndSettle();
    expect(session.listed, ['', 'xmas']);
    await tester.tap(find.text('tree'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Heated bed leveling'), findsNothing);
    await tester.tap(find.text('The plate is clear'));
    await tester.pump();
    await tester.tap(find.text('Print'));
    await tester.pumpAndSettle();
    expect(session.started.single.$1.path, 'xmas/tree.gcode');
    expect(session.started.single.$2, isNull);
    expect(find.text('open start'), findsOneWidget);
  });

  testWidgets('a refusal is shown on the page', (tester) async {
    final session = _Session(refuse: 'Printer is busy');
    await _pump(tester, session);
    await tester.tap(find.text('gold_links'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('The plate is clear'));
    await tester.pump();
    await tester.tap(find.text('Print'));
    await tester.pumpAndSettle();
    expect(find.text('Could not start: Printer is busy'), findsOneWidget);
    expect(find.text('Print'), findsOneWidget);
  });

  testWidgets('not while printing', (tester) async {
    await _pump(
      tester,
      _Session(),
      status: _status(state: PrintState.printing),
    );
    await tester.tap(find.text('star_x12'));
    await tester.pumpAndSettle();
    expect(find.text('The printer is printing'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Heated bed leveling'), findsNothing);
  });

  testWidgets('not with controls off', (tester) async {
    await _pump(tester, _Session(), controls: false);
    await tester.tap(find.text('star_x12'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Controls are off'), findsOneWidget);
  });

  testWidgets('delete asks, then goes back to a fresh grid', (tester) async {
    final session = _Session();
    await _pump(tester, session);
    await tester.tap(find.text('gold_links'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(session.deleted.single.path, 'links.gcode');
    expect(session.listed, ['', '']);
  });

  testWidgets('fits a phone on its side', (tester) async {
    await _pump(tester, _Session(), size: const Size(853, 360));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('star_x12'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('PLA   1.5 g')).bottom, lessThan(360));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('Print')).bottom, lessThan(360));
  });
}
