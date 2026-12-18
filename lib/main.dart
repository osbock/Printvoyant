// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'core/tv_pairing.dart';
import 'features/dashboard/dashboard_page.dart';
import 'features/send_to_tv/send_to_tv_page.dart';
import 'features/tv/tv_app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // The Android TV build (`--flavor tv`) is a separate, watch-only app.
  runApp(ProviderScope(child: appFlavor == 'tv' ? const TvApp() : const PrintvoyantApp()));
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
