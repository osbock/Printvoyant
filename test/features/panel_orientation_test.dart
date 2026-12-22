import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/features/panel/panel_app.dart';
import 'package:printvoyant/features/panel/panel_orientation.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File file;
  late List<List<Object?>> turned;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('panel');
    file = File('${dir.path}/panel.json');
    turned = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          turned.add(call.arguments as List<Object?>);
        }
        return null;
      },
    );
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
    dir.deleteSync(recursive: true);
  });

  ProviderContainer start() {
    final c = ProviderContainer(
      overrides: [panelFileProvider.overrideWith((ref) => file)],
    );
    addTearDown(c.dispose);
    return c;
  }

  const landscape = [
    'DeviceOrientation.landscapeLeft',
    'DeviceOrientation.landscapeRight',
  ];

  test('follows the phone until chosen, then starts the saved way', () async {
    // As written before there was an orientation.
    file.writeAsStringSync('{"printerId":"u1"}');
    final first = start();
    expect(
      await first.read(panelOrientationProvider.future),
      PanelOrientation.auto,
    );
    expect(turned, isEmpty);
    await first
        .read(panelOrientationProvider.notifier)
        .choose(PanelOrientation.landscape);
    expect(turned, [landscape]);

    turned.clear();
    final again = start();
    expect(
      await again.read(panelOrientationProvider.future),
      PanelOrientation.landscape,
    );
    expect(turned, [landscape]);
    expect(await again.read(panelPrinterProvider.future), 'u1');
  });

  test('choosing a printer keeps the orientation', () async {
    file.writeAsStringSync('{"printerId":"u1","orientation":"portrait"}');
    final c = start();
    await c.read(panelPrinterProvider.future);
    await c.read(panelPrinterProvider.notifier).choose('k2');
    expect(jsonDecode(file.readAsStringSync()), {
      'printerId': 'k2',
      'orientation': 'portrait',
    });
  });

  testWidgets('tap turns the other way and locks, hold follows the phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [panelFileProvider.overrideWith((ref) => file)],
        child: const MaterialApp(home: Scaffold(body: OrientationButton())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.screen_rotation));
    await tester.pumpAndSettle();
    expect(turned.last, landscape);

    tester.view.physicalSize = const Size(800, 384);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.screen_lock_landscape));
    await tester.pumpAndSettle();
    expect(turned.last, ['DeviceOrientation.portraitUp']);

    await tester.longPress(find.byIcon(Icons.screen_lock_portrait));
    await tester.pumpAndSettle();
    expect(turned.last, isEmpty);
    expect(find.byIcon(Icons.screen_rotation), findsOneWidget);
  });
}
