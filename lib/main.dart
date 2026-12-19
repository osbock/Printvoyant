// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'core/tv_pairing.dart';
import 'drivers/camera/rtsp.dart';
import 'features/dashboard/dashboard_page.dart';
import 'features/panel/panel_app.dart';
import 'drivers/printer/moonraker/moonraker_driver.dart';
import 'features/send_to_tv/send_to_tv_page.dart';
import 'features/tv/tv_app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // The Android TV build (`--flavor tv`) is a separate, watch-only app, and
  // the panel (`--flavor panel`, or `--dart-define=PANEL=true` on platforms
  // without flavors) a control panel at one printer.
  final Widget app = switch (appFlavor) {
    'tv' => const TvApp(),
    'panel' => const PanelApp(),
    _ when const bool.fromEnvironment('PANEL') => const PanelApp(),
    _ => const PrintvoyantApp(),
  };
  // The panel's Movement page shows where the toolhead is.
  if (app is PanelApp) MoonrakerSession.reportMotion = true;
  runApp(ProviderScope(child: app));
  _exitListener = AppLifecycleListener(onExitRequested: _beforeExit);
}

// Kept so the listener lives as long as the app.
// ignore: unused_element
AppLifecycleListener? _exitListener;

/// Closes the RTSP players before the app quits: libmpv crashes the
/// process if it is still running when the app exits (closing the Mac window).
Future<AppExitResponse> _beforeExit() async {
  await closeAllRtspPlayers();
  return AppExitResponse.exit;
}

class PrintvoyantApp extends StatelessWidget {
  const PrintvoyantApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFFE0592A);
    return MaterialApp(
      title: 'Printvoyant',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.light),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark),
      home: const DashboardPage(),
      // printvoyant://tv/pair?… from the TV app's QR code arrives as /pair?….
      onGenerateRoute: (settings) {
        final link = PairLink.tryParse(settings.name ?? '');
        if (link == null) return null;
        return MaterialPageRoute(builder: (_) => SendToTvPage(link: link));
      },
    );
  }
}
