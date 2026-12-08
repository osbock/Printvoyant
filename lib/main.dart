// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'features/dashboard/dashboard_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const ProviderScope(child: PrintvoyantApp()));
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
    );
  }
}
