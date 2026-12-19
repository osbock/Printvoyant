import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/core/printer_control.dart';
import 'package:printvoyant/core/printer_driver.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/features/panel/panel_app.dart';
import 'package:printvoyant/features/panel/panel_pages.dart';
import 'package:printvoyant/state/providers.dart';

class _Session extends Fake implements PrinterSession {
  _Session({this.refuse});
  final String? refuse;
  final sent = <ControlCommand>[];

  @override
  Set<Capability> get capabilities => const {
    Capability.home,
    Capability.jog,
    Capability.setTemps,
    Capability.fans,
    Capability.speedFactor,
    Capability.light,
    Capability.motorsOff,
    Capability.emergencyStop,
    Capability.restart,
  };

  @override
  Future<void> control(ControlCommand command) async {
    sent.add(command);
    if (refuse != null) throw ControlRejected(refuse!);
  }
}

PrinterStatus _status({
  PrintState state = PrintState.idle,
  String homed = 'xyz',
}) => PrinterStatus(
  connection: PrinterConnection.online,
  state: state,
  lightOn: false,
  speedFactor: 1.0,
  homedAxes: homed,
  position: const [100, 150, 10],
  temps: const [
    TempReading(
      id: 'extruder',
      label: 'T1',
      actual: 23,
      target: 0,
      maxTemp: 300,
    ),
    TempReading(id: 'bed', label: 'Bed', actual: 22, target: 0, maxTemp: 100),
  ],
  tools: const [
    ToolInfo(index: 0, active: true, tempId: 'extruder'),
    ToolInfo(index: 1, active: false, tempId: 'extruder1'),
  ],
  fans: const [
    FanReading(
      id: 'fan',
      label: 'Part fan',
      speed: 0,
      settable: true,
      toolTempId: 'extruder',
    ),
    FanReading(
      id: 'cavity_fan',
      label: 'Cavity fan',
      speed: 0.5,
      settable: true,
    ),
  ],
);

PrinterConfig _config({bool controls = true}) => PrinterConfig(
  id: 'u1',
  name: 'U1',
  driverId: 'moonraker',
  settings: {'host': 'printer.example', 'controls': controls},
);

Future<void> _pump(
  WidgetTester tester, {
  required _Session session,
  PrinterStatus? status,
  bool controls = true,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        printerConfigProvider.overrideWith(
          (ref, id) => _config(controls: controls),
        ),
        sessionProvider.overrideWith((ref, id) => session),
        statusProvider.overrideWith(
          (ref, id) => Stream.value(status ?? _status()),
        ),
      ],
      child: MaterialApp(
        theme: panelDarkTheme(),
        home: const PanelControlsPage(printerId: 'u1'),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('controls off: says so, cards do nothing, no stop button', (
    tester,
  ) async {
    final session = _Session();
    await _pump(tester, session: session, controls: false);
    expect(
      find.text('Controls are off. Turn them on in Settings.'),
      findsOneWidget,
    );
    expect(find.text('STOP'), findsNothing);
    await tester.tap(find.text('Heated bed'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(session.sent, isEmpty);
  });

  testWidgets('bed target: preset, then Set sends it and closes', (
    tester,
  ) async {
    final session = _Session();
    await _pump(tester, session: session);
    await tester.tap(find.text('Heated bed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('60°C'));
    await tester.pump();
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    final sent = session.sent.single as SetTarget;
    expect((sent.heaterId, sent.celsius), ('bed', 60));
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a refusal is shown and the dialog stays open', (tester) async {
    final session = _Session(refuse: 'Heater not ready');
    await _pump(tester, session: session);
    await tester.tap(find.text('Heated bed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    expect(find.text('Heater not ready'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('light switch and the part fan of the mounted toolhead', (
    tester,
  ) async {
    final session = _Session();
    await _pump(tester, session: session);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect((session.sent.single as SetLight).on, isTrue);

    await tester.tap(find.text('Fan speed, toolhead 1'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(ChoiceChip), matching: find.text('50%')),
    );
    await tester.pump();
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    final fan = session.sent.last as SetFan;
    expect((fan.fanId, fan.speed), ('fan', 0.5));
    expect(find.text('Cavity fan'), findsOneWidget);
  });

  testWidgets('movement: jog by the chosen step, home, stop', (tester) async {
    final session = _Session();
    await _pump(tester, session: session);
    await tester.tap(find.text('Movement'));
    await tester.pumpAndSettle();
    expect(find.text('X 100.0'), findsOneWidget);
    await tester.tap(find.text('1 mm'));
    await tester.pump();
    await tester.tap(find.text('X+'));
    await tester.pumpAndSettle();
    final jog = session.sent.single as Jog;
    expect((jog.axis, jog.mm), (MotionAxis.x, 1.0));
    await tester.tap(find.text('Home all'));
    await tester.pumpAndSettle();
    expect((session.sent.last as Home).axes, isEmpty);

    await tester.tap(find.text('STOP'));
    await tester.pumpAndSettle();
    expect(session.sent.last, isA<EmergencyStop>());
    expect(find.text('Printer stopped'), findsOneWidget);
    await tester.tap(find.text('Restart firmware'));
    await tester.pumpAndSettle();
    expect(session.sent.last, isA<FirmwareRestart>());
  });

  testWidgets('no motion while printing, and none on an axis not homed', (
    tester,
  ) async {
    final session = _Session();
    await _pump(
      tester,
      session: session,
      status: _status(state: PrintState.printing),
    );
    await tester.tap(find.text('Movement'));
    await tester.pumpAndSettle();
    expect(find.text('Not while printing'), findsOneWidget);
    await tester.tap(find.text('X+'));
    await tester.tap(find.text('Home all'));
    await tester.pumpAndSettle();
    expect(session.sent, isEmpty);
  });

  testWidgets('jog buttons for an axis that is not homed do nothing', (
    tester,
  ) async {
    final session = _Session();
    await _pump(
      tester,
      session: session,
      status: _status(homed: 'xy'),
    );
    await tester.tap(find.text('Movement'));
    await tester.pumpAndSettle();
    expect(find.text('Z not homed'), findsOneWidget);
    await tester.tap(find.text('Z+'));
    await tester.pumpAndSettle();
    expect(session.sent, isEmpty);
  });
}
