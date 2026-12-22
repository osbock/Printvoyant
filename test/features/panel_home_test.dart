import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/features/panel/panel_app.dart';
import 'package:printvoyant/features/panel/panel_home_page.dart';
import 'package:printvoyant/features/panel/panel_orientation.dart';
import 'package:printvoyant/features/panel/panel_pages.dart';
import 'package:printvoyant/state/providers.dart';

/// A U1-like printer: four toolheads, the fourth mounted, idle.
PrinterStatus _u1({PrintState state = PrintState.idle, JobInfo? job}) =>
    PrinterStatus(
      connection: PrinterConnection.online,
      state: state,
      job: job,
      lightOn: true,
      temps: [
        for (var i = 0; i < 4; i++)
          TempReading(
            id: i == 0 ? 'extruder' : 'extruder$i',
            label: 'T${i + 1}',
            actual: 23,
            target: 0,
          ),
        const TempReading(id: 'bed', label: 'Bed', actual: 58, target: 60),
        const TempReading(id: 'chamber', label: 'Chamber', actual: 25),
      ],
      tools: [
        for (final (i, c) in [
          0xFF2196F3,
          0xFFFFFFFF,
          0xFFF44336,
          0xFFFFC107,
        ].indexed)
          ToolInfo(
            index: i,
            active: i == 3,
            tempId: i == 0 ? 'extruder' : 'extruder$i',
            filament: FilamentInfo(type: 'PLA', colorArgb: c),
          ),
      ],
    );

Future<void> _pump(
  WidgetTester tester,
  Widget page,
  PrinterStatus status,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        statusProvider.overrideWith((ref, id) => Stream.value(status)),
      ],
      child: MaterialApp(theme: panelDarkTheme(), home: page),
    ),
  );
  await tester.pump();
}

void main() {
  for (final size in const [
    Size(1280, 800),
    Size(800, 1280),
    Size(915, 412),
    // A phone on its side, less the status and navigation bars.
    Size(800, 340),
  ]) {
    testWidgets('home lays out without overflow at $size', (tester) async {
      await _pump(tester, const PanelHomePage(printerId: 'u1'), _u1(), size);
      expect(tester.takeException(), isNull);
      expect(find.text('Controls'), findsOneWidget);
      expect(find.text('Start'), findsOneWidget);
      expect(find.text('58 / 60°C'), findsOneWidget);
      expect(find.text('PLA'), findsNWidgets(4));
    });
  }

  testWidgets('a phone upright: home fits, with the turn button', (
    tester,
  ) async {
    await _pump(
      tester,
      const PanelHomePage(printerId: 'u1'),
      _u1(),
      const Size(384, 760),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byType(OrientationButton)).right,
      lessThanOrEqualTo(384),
    );
  });

  testWidgets('home shows the job while printing', (tester) async {
    final status = _u1(
      state: PrintState.printing,
      job: const JobInfo(
        fileName: 'bracket.gcode',
        progress: 0.42,
        remaining: Duration(minutes: 75),
      ),
    );
    await _pump(
      tester,
      const PanelHomePage(printerId: 'u1'),
      status,
      const Size(1280, 800),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('bracket.gcode'), findsOneWidget);
    expect(find.textContaining('42%'), findsOneWidget);
    // Start is only offered when the printer is idle.
    expect(find.text('Start'), findsNothing);
  });

  testWidgets('printing fits a phone on its side', (tester) async {
    final status = _u1(
      state: PrintState.printing,
      job: const JobInfo(
        fileName: 'bracket.gcode',
        progress: 0.42,
        remaining: Duration(minutes: 75),
      ),
    );
    await _pump(
      tester,
      const PanelHomePage(printerId: 'u1'),
      status,
      const Size(800, 340),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('bracket.gcode'), findsOneWidget);
  });

  testWidgets('controls page shows its three tabs', (tester) async {
    await _pump(
      tester,
      const PanelControlsPage(printerId: 'u1'),
      _u1(),
      const Size(1280, 800),
    );
    expect(tester.takeException(), isNull);
    for (final tab in ['Control', 'Toolheads', 'Movement']) {
      expect(find.text(tab), findsOneWidget);
    }
    expect(find.text('ON'), findsOneWidget); // LED strip
    await tester.tap(find.text('Toolheads'));
    await tester.pumpAndSettle();
    expect(find.text('Toolhead 4'), findsOneWidget);
    expect(find.text('Mounted'), findsOneWidget);
  });
}
