import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/core/printer_control.dart';
import 'package:printvoyant/core/printer_driver.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/features/panel/panel_app.dart';
import 'package:printvoyant/features/panel/panel_filament_page.dart';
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
    Capability.filamentLoadUnload,
    Capability.filamentEdit,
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
  Widget? page,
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
        home: page ?? const PanelControlsPage(printerId: 'u1'),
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

  testWidgets('top cover: opens, shows both fans, one tap sets one', (
    tester,
  ) async {
    const exhaust = FanReading(
      id: 'exhaust_fan',
      label: 'Exhaust fan',
      speed: 0.6,
      settable: true,
    );
    const inner = FanReading(
      id: 'circulation_fan',
      label: 'Circulation fan',
      speed: 0,
      settable: true,
    );
    final base = _status(state: PrintState.printing);
    final session = _Session();
    await _pump(
      tester,
      session: session,
      status: PrinterStatus(
        connection: base.connection,
        state: base.state,
        temps: base.temps,
        tools: base.tools,
        fans: const [exhaust, inner],
        topCover: const TopCover(
          exhaust: exhaust,
          recirculation: inner,
          mode: 'External circulation',
        ),
      ),
    );
    // One card for the cover, not one per fan as well.
    expect(find.text('Exhaust fan'), findsNothing);
    await tester.tap(find.text('Top cover, External circulation'));
    await tester.pumpAndSettle();
    expect(find.text('Exhaust fan  60%'), findsOneWidget);
    expect(find.text('Recirculation fan  Off'), findsOneWidget);
    tester.view.physicalSize = const Size(853, 360);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('20%').last).bottom, lessThan(360));
    await tester.tap(find.text('80%').first);
    await tester.tap(find.text('20%').last);
    await tester.pump();
    final sent = session.sent.cast<SetFan>();
    expect(
      [for (final f in sent) (f.fanId, f.speed)],
      [('exhaust_fan', 0.8), ('circulation_fan', 0.2)],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('no top cover card without a top cover', (tester) async {
    await _pump(tester, session: _Session());
    expect(find.textContaining('Top cover'), findsNothing);
  });

  group('filament pages', () {
    const page = PanelFilamentPage(printerId: 'u1');
    PrinterStatus withTools(List<ToolInfo> tools) {
      final s = _status();
      return PrinterStatus(
        connection: s.connection,
        state: s.state,
        temps: s.temps,
        tools: tools,
      );
    }

    testWidgets('unloading mode: tick, Unload, then pull it out and OK', (
      tester,
    ) async {
      final session = _Session();
      await _pump(tester, session: session, page: page);
      await tester.tap(find.text('Unloading Mode'));
      await tester.pumpAndSettle();
      final unload = find.widgetWithText(FilledButton, 'Unload');
      expect(tester.widget<FilledButton>(unload).onPressed, isNull);
      await tester.tap(find.byIcon(Icons.radio_button_unchecked).at(1));
      await tester.pump();
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      await tester.tap(unload);
      await tester.pumpAndSettle();
      expect((session.sent.single as UnloadFilament).tool, 1);
      expect(
        find.text('All toolheads unloaded. Pull the filament out by hand.'),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Unloading Mode'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);
    });

    testWidgets('loading mode: loaded heads say so, the rest can be loaded', (
      tester,
    ) async {
      final session = _Session();
      await _pump(
        tester,
        session: session,
        page: page,
        status: withTools(const [
          ToolInfo(index: 0, active: true, loaded: true),
          ToolInfo(index: 1, active: false, loaded: false),
        ]),
      );
      await tester.tap(find.text('Loading Mode'));
      await tester.pumpAndSettle();
      expect(find.text('Loaded'), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked), findsOneWidget);
      await tester.tap(find.byIcon(Icons.radio_button_unchecked));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Load'));
      await tester.pumpAndSettle();
      expect((session.sent.single as LoadFilament).tool, 1);
      // Back by itself once loaded, as on the U1.
      expect(find.text('Loading Mode'), findsOneWidget);
    });

    testWidgets('a refused unload says so and can be closed', (tester) async {
      final session = _Session(refuse: 'Feeder busy');
      await _pump(tester, session: session, page: page);
      await tester.tap(find.text('Unloading Mode'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Unload'));
      await tester.pumpAndSettle();
      expect(find.text('Feeder busy'), findsOneWidget);
      expect(
        find.text("Toolhead 1 didn't finish. Check the printer's screen."),
        findsOneWidget,
      );
    });

    test('step text follows the printer, not the last run', () {
      expect(
        feedStepText('load_finish', 3, load: false).$1,
        'Starting toolhead 3…',
      );
      expect(
        feedStepText('unload_picking', 3, load: false).$1,
        'Attaching toolhead 3…',
      );
      expect(feedStepText('unload_heating', 3, load: false), (
        'Nozzle 3 heating…',
        true,
      ));
      expect(
        feedStepText('load_flushing', 3, load: true).$1,
        'Toolhead 3: purging old filament…',
      );
    });

    testWidgets('edit sends material, kind, brand and colour', (tester) async {
      final session = _Session();
      await _pump(tester, session: session, page: page);
      await tester.tap(find.byIcon(Icons.edit_outlined).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('PETG'));
      await tester.pump();
      await tester.tap(find.text('HF'));
      await tester.tap(find.text('Snapmaker'));
      await tester.ensureVisible(find.text('Red'));
      await tester.tap(find.text('Red'));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final f = session.sent.single as SetFilament;
      expect(
        (f.tool, f.type, f.subtype, f.vendor, f.colorArgb),
        (0, 'PETG', 'HF', 'Snapmaker', 0xFFE72F1D),
      );
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('not while printing', (tester) async {
      final session = _Session();
      await _pump(
        tester,
        session: session,
        page: page,
        status: _status(state: PrintState.printing),
      );
      expect(find.text('Not while printing'), findsOneWidget);
      await tester.tap(find.text('Unloading Mode'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
      await tester.pump();
      expect(find.byIcon(Icons.check_circle), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Unload'))
            .onPressed,
        isNull,
      );
      expect(session.sent, isEmpty);
    });

    testWidgets('fits a phone on its side without scrolling', (tester) async {
      // Galaxy S21+ on its side, less the status bar: 853 x 360 dp.
      final session = _Session();
      await _pump(tester, session: session, page: page);
      tester.view.physicalSize = const Size(853, 360);
      await tester.pumpAndSettle();
      void fits(Finder button) {
        expect(tester.getRect(button).bottom, lessThanOrEqualTo(360));
        expect(tester.takeException(), isNull);
      }

      fits(find.text('Unloading Mode'));
      await tester.tap(find.text('Loading Mode'));
      await tester.pumpAndSettle();
      fits(find.widgetWithText(FilledButton, 'Load'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unloading Mode'));
      await tester.pumpAndSettle();
      fits(find.widgetWithText(FilledButton, 'Unload'));
    });
  });
}
