import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/core/print_files.dart';
import 'package:printvoyant/core/printer_control.dart';
import 'package:printvoyant/core/printer_driver.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/features/panel/panel_app.dart';
import 'package:printvoyant/features/panel/panel_home_page.dart';
import 'package:printvoyant/features/panel/panel_print_page.dart';
import 'package:printvoyant/state/providers.dart';

class _Session extends Fake implements PrinterSession {
  _Session({this.refuse});
  final String? refuse;
  final sent = <JobCommand>[];
  final controls = <ControlCommand>[];
  final started = <(PrintFile, StartOptions?)>[];

  @override
  Future<void> control(ControlCommand command) async => controls.add(command);

  @override
  Future<void> startPrint(PrintFile file, {StartOptions? options}) async =>
      started.add((file, options));

  @override
  Set<Capability> get capabilities => const {
    Capability.pause,
    Capability.resume,
    Capability.cancel,
    Capability.emergencyStop,
    Capability.clearJob,
    Capability.startPrint,
    Capability.printOptions,
  };

  @override
  Future<void> send(JobCommand command) async {
    sent.add(command);
    if (refuse != null) throw StateError(refuse!);
  }
}

PrinterStatus _status(PrintState state) => PrinterStatus(
  connection: PrinterConnection.online,
  state: state,
  job: const JobInfo(
    fileName: 'star_x12.gcode',
    filePath: 'gems/star_x12.gcode',
    toolMap: {0: 0, 1: 3, 2: 2, 3: 1},
    progress: 0.149,
    remaining: Duration(minutes: 17),
    currentLayer: 2,
    totalLayers: 21,
  ),
  temps: const [
    TempReading(id: 'extruder1', label: 'T2', actual: 220, target: 220),
    TempReading(id: 'bed', label: 'Bed', actual: 55, target: 55),
  ],
  tools: const [
    ToolInfo(index: 0, active: false, tempId: 'extruder'),
    ToolInfo(index: 1, active: true, tempId: 'extruder1'),
  ],
);

void main() {
  late StreamController<PrinterStatus> statuses;

  Future<void> pump(
    WidgetTester tester,
    _Session session, {
    PrintState state = PrintState.printing,
    Widget page = const PanelPrintPage(printerId: 'u1'),
    bool controls = true,
    Size size = const Size(853, 360),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    statuses = StreamController<PrinterStatus>();
    addTearDown(() => unawaited(statuses.close()));
    statuses.add(_status(state));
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
          statusProvider.overrideWith((ref, id) => statuses.stream),
        ],
        child: MaterialApp(theme: panelDarkTheme(), home: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final size in const [Size(853, 360), Size(384, 830), Size(1280, 800)]) {
    testWidgets('shows the job and fits at $size', (tester) async {
      await pump(tester, _Session(), size: size);
      expect(find.text('14%'), findsOneWidget);
      expect(find.text('Layer 2 of 21'), findsOneWidget);
      expect(find.text('17m left'), findsOneWidget);
      expect(find.text('Tune'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('pause waits for the printer, then offers resume', (
    tester,
  ) async {
    final session = _Session();
    await pump(tester, session);
    await tester.tap(find.text('Pause'));
    await tester.pump();
    expect(session.sent, [JobCommand.pause]);
    // Still printing: a second tap does nothing.
    await tester.tap(find.text('Pausing…'));
    await tester.pump();
    expect(session.sent, [JobCommand.pause]);

    statuses.add(_status(PrintState.paused));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume'));
    await tester.pump();
    expect(session.sent, [JobCommand.pause, JobCommand.resume]);
    statuses.add(_status(PrintState.printing));
    await tester.pumpAndSettle();
    expect(find.text('Pause'), findsOneWidget);
  });

  testWidgets('cancel asks first', (tester) async {
    final session = _Session();
    await pump(tester, session);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep printing'));
    await tester.pumpAndSettle();
    expect(session.sent, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel print'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(session.sent, [JobCommand.cancel]);
    statuses.add(_status(PrintState.cancelled));
    await tester.pumpAndSettle();
    expect(find.text('Pause'), findsNothing);
  });

  testWidgets('a refusal is shown and the buttons come back', (tester) async {
    final session = _Session(refuse: 'Not now');
    await pump(tester, session);
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    expect(find.text('Could not pause: Not now'), findsOneWidget);
    await tester.tap(find.text('Pause'));
    await tester.pump();
    expect(session.sent.length, 2);
    await tester.pumpAndSettle();
  });

  testWidgets('controls off: says so and sends nothing', (tester) async {
    final session = _Session();
    await pump(tester, session, controls: false);
    expect(
      find.text('Controls are off. Turn them on in Settings.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Pause'));
    await tester.pump();
    expect(session.sent, isEmpty);
  });

  testWidgets('home opens the print once per job', (tester) async {
    await pump(
      tester,
      _Session(),
      page: const PanelHomePage(printerId: 'u1'),
      size: const Size(1280, 800),
    );
    expect(find.byType(PanelPrintPage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    statuses.add(_status(PrintState.paused));
    await tester.pumpAndSettle();
    expect(find.byType(PanelPrintPage), findsNothing);
    await tester.tap(find.text('star_x12.gcode'));
    await tester.pumpAndSettle();
    expect(find.byType(PanelPrintPage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    statuses.add(_status(PrintState.finished));
    await tester.pumpAndSettle();
    statuses.add(_status(PrintState.printing));
    await tester.pumpAndSettle();
    expect(find.byType(PanelPrintPage), findsOneWidget);
  });

  testWidgets('finished: Completed clears the job and goes home', (
    tester,
  ) async {
    final session = _Session();
    await pump(
      tester,
      session,
      state: PrintState.finished,
      page: const PanelHomePage(printerId: 'u1'),
      size: const Size(1280, 800),
    );
    // Home doesn't open a finished print by itself; its card does.
    expect(find.byType(PanelPrintPage), findsNothing);
    await tester.tap(find.text('Finished'));
    await tester.pumpAndSettle();
    expect(find.text('Tune'), findsNothing);
    expect(find.text('Pause'), findsNothing);
    await tester.tap(find.text('Completed'));
    await tester.pumpAndSettle();
    expect(session.controls.single, isA<ClearJob>());
    expect(find.byType(PanelPrintPage), findsNothing);
  });

  testWidgets('finished: Reprint asks, then prints with the same toolheads', (
    tester,
  ) async {
    final session = _Session();
    await pump(tester, session, state: PrintState.finished);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Reprint'));
    await tester.pumpAndSettle();
    expect(
      find.text('It uses the same toolheads and filament.'),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Reprint'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('The plate is clear'));
    await tester.pump();
    await tester.tap(find.text('Print'));
    await tester.pumpAndSettle();
    final (file, options) = session.started.single;
    expect(file.path, 'gems/star_x12.gcode');
    expect(options!.toolMap, {0: 0, 1: 3, 2: 2, 3: 1});
    expect(options.bedLeveling, isTrue);
    // Back on the print page, which shows the new print once it runs.
    expect(find.byType(PanelPrintPage), findsOneWidget);
  });
}
