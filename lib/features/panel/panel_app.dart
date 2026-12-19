// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// The control panel (`--flavor panel`, docs/PANEL_SPEC.md): a phone or
/// tablet mounted at one printer, laid out like the Snapmaker U1's own
/// screen but made to be read from standing height (§6.0).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/models.dart';
import '../../state/providers.dart';
import '../printer_edit/printer_edit_page.dart';
import 'panel_home_page.dart';

class PanelApp extends StatelessWidget {
  const PanelApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Printvoyant Panel',
      debugShowCheckedModeBanner: false,
      theme: panelDarkTheme(),
      // Every page keeps clear of the status and navigation bars, which sit
      // at the side when a phone is turned on its side.
      builder: (context, child) => ColoredBox(
        color: Colors.black,
        child: SafeArea(child: child ?? const SizedBox.shrink()),
      ),
      home: const PanelRoot(),
    );
  }
}

/// High-contrast dark theme (spec §6.0): true black, near-white text, a
/// bright amber accent with black text on it. Every text colour is at
/// least 7:1 against the background it sits on.
ThemeData panelDarkTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFFFC400), // amber, 12:1 on black
    onPrimary: Colors.black,
    secondary: Color(0xFF80DEEA), // light cyan
    onSecondary: Colors.black,
    error: Color(0xFFFF8A80),
    onError: Colors.black,
    surface: Colors.black,
    onSurface: Color(0xFFFAFAFA),
    surfaceContainerLowest: Colors.black,
    surfaceContainerLow: Color(0xFF141414),
    surfaceContainer: Color(0xFF1C1C1C),
    surfaceContainerHigh: Color(0xFF262626),
    surfaceContainerHighest: Color(0xFF303030),
    onSurfaceVariant: Color(0xFFE0E0E0), // labels: dimmer by size, not contrast
    outline: Color(0xFFBDBDBD),
    outlineVariant: Color(0xFF757575),
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: Colors.black,
    // The theme's text styles carry colours only; sizes come from typography.
    textTheme: base.textTheme
        .merge(base.typography.englishLike)
        .apply(
          fontSizeFactor: 1.2,
          bodyColor: scheme.onSurface,
          displayColor: scheme.onSurface,
        ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainer,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant, width: 1.5),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      // Selected is a filled block with dark text, not only a tint (§6.0).
      indicator: BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(12),
      ),
      indicatorSize: TabBarIndicatorSize.tab,
      labelColor: scheme.onPrimary,
      unselectedLabelColor: scheme.onSurface,
      labelStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
      unselectedLabelStyle: const TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w500,
      ),
      dividerColor: Colors.transparent,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 56),
        textStyle: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    listTileTheme: ListTileThemeData(
      textColor: scheme.onSurface,
      iconColor: scheme.onSurface,
      titleTextStyle: const TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w500,
      ),
      minVerticalPadding: 14,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.black,
      foregroundColor: Color(0xFFFAFAFA),
      centerTitle: true,
      titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
    ),
  );
}

/// Which printer this panel is for (one per device, spec P4). Kept in
/// panel.json next to printers.json.
class PanelPrinterNotifier extends AsyncNotifier<String?> {
  Future<File> get _file async =>
      File('${(await getApplicationSupportDirectory()).path}/panel.json');

  @override
  Future<String?> build() async {
    try {
      final f = await _file;
      if (!await f.exists()) return null;
      final json = jsonDecode(await f.readAsString());
      return json is Map ? json['printerId'] as String? : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> choose(String? id) async {
    final f = await _file;
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode({'printerId': id}));
    state = AsyncData(id);
  }
}

final panelPrinterProvider =
    AsyncNotifierProvider<PanelPrinterNotifier, String?>(
      PanelPrinterNotifier.new,
    );

/// The printer this panel shows: the chosen one, or the only one there is.
final panelPrinterConfigProvider = Provider<PrinterConfig?>((ref) {
  final printers = ref.watch(printersProvider).value ?? const <PrinterConfig>[];
  final chosen = ref.watch(panelPrinterProvider).value;
  return printers.where((p) => p.id == chosen).firstOrNull ??
      (printers.length == 1 ? printers.single : null);
});

/// Home for the chosen printer, or the setup screen when there is none.
class PanelRoot extends ConsumerWidget {
  const PanelRoot({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final printers = ref.watch(printersProvider);
    final chosen = ref.watch(panelPrinterProvider);
    if (printers.isLoading || chosen.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (printers.hasError) {
      // Never fall through to setup here: adding a printer now would save a
      // list without the ones that failed to load.
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 64),
                const SizedBox(height: 16),
                Text(
                  'Could not load the saved printers.',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text('${printers.error}', textAlign: TextAlign.center),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () => ref.invalidate(printersProvider),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final printer = ref.watch(panelPrinterConfigProvider);
    if (printer == null) return const PanelSetupPage();
    return PanelHomePage(printerId: printer.id);
  }
}

/// Pick the printer this panel is for, or add one.
class PanelSetupPage extends ConsumerWidget {
  const PanelSetupPage({super.key, this.canGoBack = false});
  final bool canGoBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final printers =
        ref.watch(printersProvider).value ?? const <PrinterConfig>[];
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Which printer is this panel for?'),
        automaticallyImplyLeading: canGoBack,
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (printers.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Text(
                'Add the printer this panel sits next to.',
                style: theme.textTheme.titleLarge,
              ),
            ),
          for (final p in printers)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Card(
                child: ListTile(
                  leading: const Icon(Icons.print_outlined, size: 32),
                  title: Text(p.name),
                  trailing: const Icon(Icons.chevron_right, size: 32),
                  onTap: () async {
                    await ref.read(panelPrinterProvider.notifier).choose(p.id);
                    if (canGoBack && context.mounted) {
                      Navigator.of(context).pop();
                    }
                  },
                ),
              ),
            ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('Add printer'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const PrinterEditPage()),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
