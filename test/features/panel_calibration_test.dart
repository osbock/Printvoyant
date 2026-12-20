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
    Capability.calibrateOffsets,
  };

  @override
  Future<void> control(ControlCommand command) {
    sent.add(command);
    // Offset steps answer at once; the printer reports them done later.
    return command is OffsetCalibration ? Future.value() : running.future;
  }
}

PrinterStatus _status({
  PrintState state = PrintState.idle,
  BedLevelProgress? level,
  String? offset,
}) => PrinterStatus(
  connection: PrinterConnection.online,
  state: state,
  bedLevel: level,
  offsetStep: offset,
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
    expect(find.text('This printer doesn\'t offer it'), findsNothing);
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

  group('multi-toolhead offset', () {
    Future<void> report(WidgetTester tester, String step) async {
      _statuses.add(_status(offset: step));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
    }

    String gcode(ControlCommand c) {
      final o = c as OffsetCalibration;
      return '${o.action.name} ${o.tool}';
    }

    testWidgets('the U1 run: brush each nozzle, plate off, probe, exit', (
      tester,
    ) async {
      final session = _Session();
      await _pump(
        tester,
        session,
        page: const PanelOffsetPage(printerId: 'u1'),
      );
      await tester.tap(find.text('Start'));
      await tester.pump();
      expect(gcode(session.sent.last), 'prestart 0');
      expect(find.text('Homing and measuring the plate…'), findsOneWidget);
      await report(tester, 'prehoming');
      expect(session.sent, hasLength(1));
      await report(tester, 'prehoming_done');
      for (var t = 0; t < 4; t++) {
        final p = t == 0 ? 'extruder_' : 'extruder${t}_';
        expect(gcode(session.sent.last), 'heat $t');
        await report(tester, '${p}heated');
        expect(gcode(session.sent.last), 'autoClean $t');
        await report(tester, '${p}nozzle_auto_cleaned');
        expect(gcode(session.sent.last), 'manualClean $t');
        await report(tester, '${p}nozzle_clean');
        expect(find.text('Brush nozzle ${t + 1}'), findsOneWidget);
        expect(tester.getRect(find.text('Next')).bottom, lessThan(360));
        final before = session.sent.length;
        await report(tester, '${p}nozzle_clean');
        expect(session.sent, hasLength(before), reason: 'waits for Next');
        await tester.tap(find.text('Next'));
        await tester.pump();
        expect(gcode(session.sent.last), 'waitCool $t');
        await report(tester, '${p}wait_cooled');
      }
      expect(find.text('Remove the build plate'), findsOneWidget);
      await tester.tap(find.text('Next'));
      await tester.pump();
      expect(gcode(session.sent.last), 'detectPlate 0');
      await report(tester, 'plate_detected');
      for (var t = 0; t < 3; t++) {
        expect(gcode(session.sent.last), 'probe $t');
        await report(tester, 'extruder${t == 0 ? '' : t}_calibration_done');
      }
      expect(gcode(session.sent.last), 'probe 3');
      await report(tester, 'save_result_completed');
      expect(find.text('Offsets saved'), findsOneWidget);
      expect(session.sent, hasLength(1 + 4 * 4 + 1 + 4));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(gcode(session.sent.last), 'exit 0');
      expect(find.byType(PanelOffsetPage), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('stopping partway leaves calibration mode', (tester) async {
      final session = _Session();
      await _pump(
        tester,
        session,
        page: const PanelOffsetPage(printerId: 'u1'),
      );
      await tester.tap(find.text('Start'));
      await tester.pump();
      await tester.tap(find.byTooltip('Exit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      expect(gcode(session.sent.last), 'exit 0');
      expect(find.byType(PanelOffsetPage), findsNothing);
    });

    testWidgets('a failed step shows and offers exit', (tester) async {
      final session = _Session();
      await _pump(
        tester,
        session,
        page: const PanelOffsetPage(printerId: 'u1'),
      );
      await tester.tap(find.text('Start'));
      await tester.pump();
      await report(tester, 'prehoming_failed');
      expect(
        find.text('The printer reports "prehoming_failed"'),
        findsOneWidget,
      );
      expect(session.sent, hasLength(1));
    });
  });
}
