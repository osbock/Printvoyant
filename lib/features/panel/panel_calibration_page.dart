// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// Device Calibration, as on the U1 (PANEL_SPEC §6.2). Heated bed leveling
/// runs from here; the other two stay on the printer's screen until what
/// they send is known.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/printer_control.dart';
import '../../core/printer_driver.dart';
import '../../core/printer_status.dart';
import '../../state/providers.dart';
import 'panel_controls.dart';
import 'panel_widgets.dart';

const _bigText = TextStyle(fontSize: 22);

class PanelCalibrationPage extends ConsumerWidget {
  const PanelCalibrationPage({super.key, required this.printerId});
  final String printerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final caps =
        ref.watch(sessionProvider(printerId))?.capabilities ??
        const <Capability>{};
    const onPrinter = Text(
      'On the printer\'s screen for now',
      style: TextStyle(fontSize: 18),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Device calibration')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.grid_on, size: 30),
                  title: const Text('Heated bed leveling', style: _bigText),
                  subtitle: caps.contains(Capability.levelBed)
                      ? null
                      : const Text(
                          'This printer doesn\'t offer it',
                          style: TextStyle(fontSize: 18),
                        ),
                  trailing: const Icon(Icons.chevron_right, size: 32),
                  enabled: caps.contains(Capability.levelBed),
                  onTap: () => unawaited(
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => PanelBedLevelPage(printerId: printerId),
                      ),
                    ),
                  ),
                ),
                const ListTile(
                  enabled: false,
                  leading: Icon(Icons.join_inner, size: 30),
                  title: Text(
                    'Multi-toolhead offset calibration',
                    style: _bigText,
                  ),
                  subtitle: onPrinter,
                ),
                const ListTile(
                  enabled: false,
                  leading: Icon(Icons.vibration, size: 30),
                  title: Text('Vibration compensation', style: _bigText),
                  subtitle: onPrinter,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Heated bed leveling: about ten minutes, following the printer's own
/// progress (preheating, then 169 points probed).
class PanelBedLevelPage extends ConsumerStatefulWidget {
  const PanelBedLevelPage({super.key, required this.printerId});
  final String printerId;

  @override
  ConsumerState<PanelBedLevelPage> createState() => _BedLevelState();
}

enum _Phase { ready, running, done }

class _BedLevelState extends ConsumerState<PanelBedLevelPage> {
  _Phase _phase = _Phase.ready;
  bool _plateClear = false;

  /// Whether the printer has reported this run's probing; before that its
  /// progress is still the last run's.
  bool _seenProbing = false;

  Future<void> _start() async {
    setState(() {
      _phase = _Phase.running;
      _seenProbing = false;
    });
    final ok = await sendControl(
      context,
      ref,
      widget.printerId,
      const LevelBed(),
    );
    if (!mounted) return;
    setState(() => _phase = ok ? _Phase.done : _Phase.ready);
  }

  String _progressText(BedLevelProgress? p) {
    if (p == null || !_seenProbing) {
      return 'Homing, checking the plate and cleaning the nozzle…';
    }
    return switch (p.stage) {
      'preheating' when p.preheatLeft != null =>
        'Letting the bed settle: ${p.preheatLeft!.inSeconds} s',
      'preheating' => 'Letting the bed settle…',
      'prescanning' => 'Finding the plate…',
      'probing' when p.point != null && p.points != null =>
        'Probing point ${p.point} of ${p.points}',
      _ => 'Probing the bed…',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status =
        ref.watch(statusProvider(widget.printerId)).value ??
        const PrinterStatus.connecting();
    final progress = status.bedLevel;
    if (_phase == _Phase.running && (progress?.running ?? false)) {
      _seenProbing = true;
    }
    final blocked = motionBlocked(ref, widget.printerId, Capability.levelBed);
    final probing =
        _seenProbing &&
        progress?.stage == 'probing' &&
        (progress?.points ?? 0) > 0;

    final List<Widget> body = switch (_phase) {
      _Phase.ready => [
        if (blocked != null) NotYetNote(blocked),
        const Text(
          'Heats the bed, homes, cleans nozzle 1 and probes the plate: '
          'about 10 minutes, heaters off at the end.',
          style: TextStyle(fontSize: 20),
        ),
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: const Text('The plate is clear', style: _bigText),
          value: _plateClear,
          onChanged: (v) => setState(() => _plateClear = v),
        ),
        SizedBox(
          height: 72,
          child: FilledButton.icon(
            onPressed: blocked != null || !_plateClear ? null : _start,
            icon: const Icon(Icons.play_arrow, size: 36),
            label: const Text(
              'Start',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ],
      _Phase.running => [
        Text(
          _progressText(progress),
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 16),
        LinearProgressIndicator(
          value: probing ? progress!.point! / progress.points! : null,
          minHeight: 14,
          borderRadius: BorderRadius.circular(7),
        ),
        const SizedBox(height: 16),
        const Text(
          'STOP at the top halts the printer at once.',
          style: TextStyle(fontSize: 18),
        ),
      ],
      _Phase.done => [
        Text(
          'Bed leveling done',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 72,
          child: FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text(
              'OK',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ],
    };

    return PopScope(
      // Leaving mid-run would hide its progress; the printer keeps going.
      canPop: _phase != _Phase.running,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Heated bed leveling'),
          automaticallyImplyLeading: _phase != _Phase.running,
          actions: [EmergencyStopButton(printerId: widget.printerId)],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          children: body,
        ),
      ),
    );
  }
}
