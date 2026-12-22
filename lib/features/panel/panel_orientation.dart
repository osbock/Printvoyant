// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// Which way up the panel is, and what it keeps in panel.json. A phone in a
/// tilted holder can't tell which way it is held, so the panel can be locked
/// to landscape or portrait (PANEL_SPEC §3).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// Where panel.json is: next to printers.json.
final panelFileProvider = FutureProvider<File>(
  (ref) async =>
      File('${(await getApplicationSupportDirectory()).path}/panel.json'),
);

/// What [f] holds; empty when it is missing or unreadable.
Map<String, Object?> readPanelFile(File f) {
  try {
    final json = jsonDecode(f.readAsStringSync());
    return json is Map ? json.cast<String, Object?>() : {};
  } catch (_) {
    return {};
  }
}

/// Sets [key] and keeps the rest. Read and written in one go, so two
/// changes can't undo each other.
void writePanelFile(File f, String key, Object? value) {
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(jsonEncode({...readPanelFile(f), key: value}));
}

enum PanelOrientation {
  /// Follow the phone.
  auto([]),

  /// Either side up, so a holder can have the plug left or right.
  landscape([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]),
  portrait([DeviceOrientation.portraitUp]);

  const PanelOrientation(this.allowed);

  /// What the system may turn to; empty means any.
  final List<DeviceOrientation> allowed;
}

class PanelOrientationNotifier extends AsyncNotifier<PanelOrientation> {
  @override
  Future<PanelOrientation> build() async {
    try {
      final f = await ref.watch(panelFileProvider.future);
      final saved = PanelOrientation.values
          .asNameMap()[readPanelFile(f)['orientation']];
      if (saved != null && saved != PanelOrientation.auto) {
        await SystemChrome.setPreferredOrientations(saved.allowed);
      }
      return saved ?? PanelOrientation.auto;
    } catch (_) {
      return PanelOrientation.auto;
    }
  }

  /// Turns the panel, and keeps it for the next start.
  Future<void> choose(PanelOrientation o) async {
    state = AsyncData(o);
    await SystemChrome.setPreferredOrientations(o.allowed);
    try {
      writePanelFile(
        await ref.read(panelFileProvider.future),
        'orientation',
        o.name,
      );
    } catch (_) {
      // It turned; only the next start won't know.
    }
  }
}

final panelOrientationProvider =
    AsyncNotifierProvider<PanelOrientationNotifier, PanelOrientation>(
      PanelOrientationNotifier.new,
    );

/// A small button that turns the panel the other way and locks it there.
/// Holding it goes back to following the phone.
class OrientationButton extends ConsumerWidget {
  const OrientationButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now =
        ref.watch(panelOrientationProvider).value ?? PanelOrientation.auto;
    final size = MediaQuery.sizeOf(context);
    final other = size.width >= size.height
        ? PanelOrientation.portrait
        : PanelOrientation.landscape;

    void choose(PanelOrientation o, String message) {
      unawaited(ref.read(panelOrientationProvider.notifier).choose(o));
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 3),
            content: Text(message, style: const TextStyle(fontSize: 18)),
          ),
        );
    }

    return Semantics(
      button: true,
      label: 'Turn to ${other.name}',
      child: InkResponse(
        radius: 26,
        onTap: () => choose(
          other,
          'Locked to ${other.name}. Hold the button to follow the phone.',
        ),
        onLongPress: () => choose(PanelOrientation.auto, 'Following the phone'),
        child: SizedBox(
          width: 44,
          height: 56,
          child: Icon(switch (now) {
            PanelOrientation.auto => Icons.screen_rotation,
            PanelOrientation.landscape => Icons.screen_lock_landscape,
            PanelOrientation.portrait => Icons.screen_lock_portrait,
          }, size: 28),
        ),
      ),
    );
  }
}
