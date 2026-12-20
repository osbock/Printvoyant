import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/core/printer_control.dart';
import 'package:printvoyant/core/printer_driver.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/features/panel/panel_app.dart';
import 'package:printvoyant/features/panel/panel_calibration_page.dart';
import 'package:printvoyant/features/panel/panel_pages.dart';
import 'package:printvoyant/state/providers.dart';

class _Session extends Fake implements PrinterSession {
  final sent = <ControlCommand>[];
  final running = Completer<void>();

  @override
  Set<Capability> get capabilities => {
    Capability.emergencyStop,
    Capability.levelBed,
    Capability.calibrateVibration,
  };

  @override
  Future<void> control(ControlCommand command) {
    sent.add(command);
    return running.future;
  }
}

PrinterStatus _status({
  PrintState state = PrintState.idle,
  BedLevelProgress? level,
}) => PrinterStatus(
  connection: PrinterConnection.online,
  state: state,
  bedLevel: level,
);

late StreamController<PrinterStatus> _statuses;

Future<void> _pump(
  WidgetTester tester,
  _Session session, {
  PrintState state = PrintState.idle,
  Widget page = const PanelBedLevelPage(printerId: 'u1'),
  Size size = const Size(853, 360),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  _statuses = StreamController<PrinterStatus>();
  addTearDown(() => unawaited(_statuses.close()));
  _statuses.add(
    _status(
      state: state,
      // The last run's, still reported.
      level: const BedLevelProgress(
        stage: 'completed',
        point: 169,
        points: 169,
      ),
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        printerConfigProvider.overrideWith(
          (ref, id) => PrinterConfig(
            id: 'u1',
            name: 'U1',
            driverId: 'moonraker',
            settings: const {'host': 'printer.example', 'controls': true},
          ),
        ),
        sessionProvider.overrideWith((ref, id) => session),
        statusProvider.overrideWith((ref, id) => _statuses.stream),
      ],
      child: MaterialApp(theme: panelDarkTheme(), home: page),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('settings leads to bed leveling; the other two say where', (
    tester,
  ) async {
    await _pump(
      tester,
      _Session(),
      page: const PanelSettingsPage(printerId: 'u1'),
      size: const Size(1280, 800),
    );
    await tester.tap(find.text('Device calibration'));
    await tester.pumpAndSettle();
    expect(find.text('On the printer\'s screen for now'), findsOneWidget);
    await tester.tap(find.text('Heated bed leveling'));
    await tester.pumpAndSettle();
    expect(find.byType(PanelBedLevelPage), findsOneWidget);
  });

  testWidgets('plate first, then progress from the printer, then done', (
    tester,
  ) async {
    final session = _Session();
    await _pump(tester, session);
    expect(tester.takeException(), isNull);
    // All of it fits a phone on its side.
    expect(tester.getRect(find.text('Start')).bottom, lessThan(360));
    await tester.tap(find.text('Start'));
    await tester.pump();
    expect(session.sent, isEmpty);
    await tester.tap(find.text('The plate is clear'));
    await tester.pump();
    await tester.tap(find.text('Start'));
    await tester.pump();
    expect(session.sent.single, isA<LevelBed>());
    // The last run's "completed" doesn't count.
    expect(find.textContaining('cleaning the nozzle'), findsOneWidget);

    _statuses.add(
      _status(
        level: const BedLevelProgress(
          stage: 'preheating',
          preheatLeft: Duration(seconds: 42),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Letting the bed settle: 42 s'), findsOneWidget);
    _statuses.add(
      _status(
        level: const BedLevelProgress(stage: 'probing', point: 57, points: 169),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Probing point 57 of 169'), findsOneWidget);
    expect(tester.takeException(), isNull);

    session.running.complete();
    await tester.pumpAndSettle();
    expect(find.text('Bed leveling done'), findsOneWidget);
  });

  testWidgets('not while printing', (tester) async {
    final session = _Session();
    await _pump(tester, session, state: PrintState.printing);
    expect(find.text('Not while printing'), findsOneWidget);
    await tester.tap(find.text('The plate is clear'));
    await tester.pump();
    await tester.tap(find.text('Start'));
    await tester.pump();
    expect(session.sent, isEmpty);
  });

  testWidgets('vibration: no plate question, a clock while it runs', (
    tester,
  ) async {
    final session = _Session();
    await _pump(
      tester,
      session,
      page: const PanelVibrationPage(printerId: 'u1'),
    );
    expect(find.text('The plate is clear'), findsNothing);
    expect(tester.getRect(find.text('Start')).bottom, lessThan(360));
    await tester.tap(find.text('Start'));
    await tester.pump();
    expect(session.sent.single, isA<CalibrateVibration>());
    expect(find.text('Measuring vibration… 0:00'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.textContaining('Measuring vibration… 0:0'), findsOneWidget);
    // No way back while it runs; STOP stays.
    expect(find.byType(BackButton), findsNothing);
    expect(find.text('STOP'), findsOneWidget);
    session.running.complete();
    await tester.pumpAndSettle();
    expect(find.text('Vibration compensation done'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byType(PanelVibrationPage), findsNothing);
  });
}
