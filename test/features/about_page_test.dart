import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:printvoyant/features/about/about_page.dart';

void main() {
  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'Printvoyant',
      packageName: 'io.github.osbock.printvoyant',
      version: '1.2.3',
      buildNumber: '42',
      buildSignature: '',
    );
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: AboutPage()));
    await tester.pumpAndSettle();
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    testWidgets('offers Ko-fi on ${platform.name}', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      await pump(tester);
      expect(find.text('Support on Ko-fi'), findsOneWidget);
      expect(find.text('Version 1.2.3 (42)'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('no donation link on iOS', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await pump(tester);
    expect(find.text('Support on Ko-fi'), findsNothing);
    expect(find.textContaining('Ko-fi'), findsNothing);
    expect(find.text('Source code'), findsOneWidget);
    expect(find.text('Version 1.2.3 (42)'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  test('version label drops the Android ABI prefix', () {
    PackageInfo info(String build) => PackageInfo(
      appName: '',
      packageName: '',
      version: '0.0.4',
      buildNumber: build,
    );
    expect(
      versionLabel(info('2005'), TargetPlatform.android),
      'Version 0.0.4 (5)',
    );
    expect(
      versionLabel(info('5'), TargetPlatform.android),
      'Version 0.0.4 (5)',
    );
    expect(versionLabel(info('5'), TargetPlatform.iOS), 'Version 0.0.4 (5)');
    expect(versionLabel(info(''), TargetPlatform.macOS), 'Version 0.0.4');
  });
}
