import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/core/printer_control.dart';
import 'package:printvoyant/core/printer_driver.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/features/panel/panel_app.dart';
import 'package:printvoyant/features/panel/panel_print_page.dart';
import 'package:printvoyant/features/panel/panel_skip_page.dart';
import 'package:printvoyant/state/providers.dart';

class _Session extends Fake implements PrinterSession {
  final sent = <ControlCommand>[];

  @override
  Set<Capability> get capabilities => const {
    Capability.pause,
    Capability.resume,
    Capability.cancel,
    Capability.emergencyStop,
    Capability.skipObjects,
  };

  @override
  Future<void> control(ControlCommand command) async => sent.add(command);
}

PrintObject _o(String name, double x, double y, {bool skipped = false}) =>
    PrintObject(
      name: name,
      center: (x, y),
      outline: [
        (x - 10, y - 8),
        (x + 10, y - 8),
        (x + 10, y + 8),
        (x - 10, y + 8),
      ],
      skipped: skipped,
    );

PrinterStatus _status(List<PrintObject> objects) => PrinterStatus(
  connection: PrinterConnection.online,
  state: PrintState.printing,
  job: const JobInfo(fileName: 'menorah.gcode', progress: 0.2),
  objects: objects,
);

final _four = [
  _o('MENORAH_CLASSIC.STL_ID_0_COPY_0', 149, 138),
  _o('MENORAH_CLASSIC.STL_ID_1_COPY_0', 149, 116),
  _o('MENORAH_MODERN.STL_ID_2_COPY_0', 122, 157),
  _o('MENORAH_MODERN.STL_ID_3_COPY_0', 125, 129, skipped: true),
];

Future<void> _pump(
  WidgetTester tester,
  _Session session,
  List<PrintObject> objects, {
  Widget page = const PanelSkipObjectsPage(printerId: 'u1'),
  Size size = const Size(853, 360),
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
            settings: const {'host': 'printer.example', 'controls': true},
          ),
        ),
        sessionProvider.overrideWith((ref, id) => session),
        statusProvider.overrideWith(
          (ref, id) => Stream.value(_status(objects)),
        ),
      ],
      child: MaterialApp(theme: panelDarkTheme(), home: page),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('print page offers Skip with several objects', (tester) async {
    await _pump(
      tester,
      _Session(),
      _four,
      page: const PanelPrintPage(printerId: 'u1'),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    expect(find.byType(PanelSkipObjectsPage), findsOneWidget);
  });

  testWidgets('no Skip with only one object', (tester) async {
    await _pump(tester, _Session(), [
      _four.first,
    ], page: const PanelPrintPage(printerId: 'u1'));
    expect(find.text('Skip'), findsNothing);
  });

  for (final size in const [Size(853, 360), Size(384, 830)]) {
    testWidgets('tick, ask, skip; skipped ones stay out (at $size)', (
      tester,
    ) async {
      final session = _Session();
      await _pump(tester, session, _four, size: size);
      expect(tester.takeException(), isNull);
      expect(find.text('menorah classic'), findsNWidgets(2));
      expect(find.text('Skipped'), findsOneWidget);
      // Nothing ticked: nothing to skip.
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      // The skipped one can't be ticked again.
      await tester.tap(find.text('Skipped'));
      await tester.tap(find.text('menorah modern').first);
      await tester.pump();
      await tester.tap(find.text('Skip 1'));
      await tester.pumpAndSettle();
      expect(find.text('Skip this object?'), findsOneWidget);
      await tester.tap(find.text('Keep printing'));
      await tester.pumpAndSettle();
      expect(session.sent, isEmpty);

      await tester.tap(find.text('Skip 1'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Skip'),
        ),
      );
      await tester.pumpAndSettle();
      expect((session.sent.single as SkipObjects).names, [
        'MENORAH_MODERN.STL_ID_2_COPY_0',
      ]);
    });
  }

  testWidgets('a tap on the map picks the object there', (tester) async {
    await _pump(tester, _Session(), _four, size: const Size(1280, 800));
    final map = tester.getRect(find.byKey(const Key('skip-map')));
    // Empty space between the objects picks nothing.
    await tester.tapAt(map.center);
    await tester.pump();
    expect(find.text('Skip'), findsOneWidget);
    // Object 1 (149, 138) is right of the middle of them all (135.5, 136.5).
    final scale = map.height / ((165 - 108) * 1.2);
    final one = map.center + Offset(13.5 * scale, -1.5 * scale);
    await tester.tapAt(one);
    await tester.pump();
    expect(find.text('Skip 1'), findsOneWidget);
    // Tapping it again lets it go.
    await tester.tapAt(one);
    await tester.pump();
    expect(find.text('Skip'), findsOneWidget);
  });
}
