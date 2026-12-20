// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// Device Calibration, as on the U1 (PANEL_SPEC §6.2). Heated bed leveling
/// and vibration compensation run from here; multi-toolhead offset stays on
/// the printer's screen until what it sends is known.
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
                ListTile(
                  leading: const Icon(Icons.vibration, size: 30),
                  title: const Text('Vibration compensation', style: _bigText),
                  subtitle: caps.contains(Capability.calibrateVibration)
                      ? null
                      : const Text(
                          'This printer doesn\'t offer it',
                          style: TextStyle(fontSize: 18),
                        ),
                  trailing: const Icon(Icons.chevron_right, size: 32),
                  enabled: caps.contains(Capability.calibrateVibration),
                  onTap: () => unawaited(
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            PanelVibrationPage(printerId: printerId),
                      ),
                    ),
                  ),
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
class PanelBedLevelPage extends StatelessWidget {
  const PanelBedLevelPage({super.key, required this.printerId});
  final String printerId;

  @override
  Widget build(BuildContext context) => _RunPage(
    printerId: printerId,
    title: 'Heated bed leveling',
    about:
        'Heats the bed, homes, cleans nozzle 1 and probes the plate: '
        'about 10 minutes, heaters off at the end.',
    needsClearPlate: true,
    command: const LevelBed(),
    capability: Capability.levelBed,
    done: 'Bed leveling done',
    progress: (status, fresh, _) {
      final p = status.bedLevel;
      if (p == null || !fresh) {
        return ('Homing, checking the plate and cleaning the nozzle…', null);
      }
      return switch (p.stage) {
        'preheating' when p.preheatLeft != null => (
          'Letting the bed settle: ${p.preheatLeft!.inSeconds} s',
          null,
        ),
        'preheating' => ('Letting the bed settle…', null),
        'prescanning' => ('Finding the plate…', null),
        'probing' when p.point != null && (p.points ?? 0) > 0 => (
          'Probing point ${p.point} of ${p.points}',
          p.point! / p.points!,
        ),
        _ => ('Probing the bed…', null),
      };
    },
    // Before this run's probing shows, the printer still reports the last.
    fresh: (status) => status.bedLevel?.running ?? false,
  );
}

/// Vibration compensation: the toolhead shakes while the printer measures,
/// about five minutes; the printer keeps the result.
class PanelVibrationPage extends StatelessWidget {
  const PanelVibrationPage({super.key, required this.printerId});
  final String printerId;

  @override
  Widget build(BuildContext context) => _RunPage(
    printerId: printerId,
    title: 'Vibration compensation',
    about:
        'Homes, then shakes the toolhead to measure how the printer '
        'vibrates, and keeps the result: about 5 minutes, and loud.',
    needsClearPlate: false,
    command: const CalibrateVibration(),
    capability: Capability.calibrateVibration,
    done: 'Vibration compensation done',
    progress: (_, _, elapsed) => (
      'Measuring vibration… '
          '${elapsed.inMinutes}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}',
      null,
    ),
  );
}

enum _Phase { ready, running, done }

/// One calibration: what it does, Start, its progress, then done.
class _RunPage extends ConsumerStatefulWidget {
  const _RunPage({
    required this.printerId,
    required this.title,
    required this.about,
    required this.needsClearPlate,
    required this.command,
    required this.capability,
    required this.done,
    required this.progress,
    this.fresh,
  });
  final String printerId;
  final String title;
  final String about;
  final bool needsClearPlate;
  final ControlCommand command;
  final Capability capability;
  final String done;

  /// The line to show while it runs, and how far it is (null: unknown).
  /// [fresh] says whether the printer has reported this run yet.
  final (String, double?) Function(
    PrinterStatus status,
    bool fresh,
    Duration elapsed,
  )
  progress;

  /// Whether [status] shows this run under way, as opposed to the last.
  final bool Function(PrinterStatus status)? fresh;

  @override
  ConsumerState<_RunPage> createState() => _RunState();
}

class _RunState extends ConsumerState<_RunPage> {
  _Phase _phase = _Phase.ready;
  bool _plateClear = false;
  bool _fresh = false;
  final _clock = Stopwatch();
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _phase = _Phase.running;
      _fresh = false;
    });
    _clock
      ..reset()
      ..start();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    final ok = await sendControl(
      context,
      ref,
      widget.printerId,
      widget.command,
    );
    _tick?.cancel();
    _clock.stop();
    if (!mounted) return;
    setState(() => _phase = ok ? _Phase.done : _Phase.ready);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status =
        ref.watch(statusProvider(widget.printerId)).value ??
        const PrinterStatus.connecting();
    if (_phase == _Phase.running && (widget.fresh?.call(status) ?? true)) {
      _fresh = true;
    }
    final blocked = motionBlocked(ref, widget.printerId, widget.capability);
    final heading = theme.textTheme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w700,
    );

    final List<Widget> body = switch (_phase) {
      _Phase.ready => [
        if (blocked != null) NotYetNote(blocked),
        Text(widget.about, style: const TextStyle(fontSize: 20)),
        if (widget.needsClearPlate)
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: const Text('The plate is clear', style: _bigText),
            value: _plateClear,
            onChanged: (v) => setState(() => _plateClear = v),
          )
        else
          const SizedBox(height: 16),
        SizedBox(
          height: 72,
          child: FilledButton.icon(
            onPressed:
                blocked != null || (widget.needsClearPlate && !_plateClear)
                ? null
                : _start,
            icon: const Icon(Icons.play_arrow, size: 36),
            label: const Text(
              'Start',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ],
      _Phase.running => () {
        final (line, part) = widget.progress(status, _fresh, _clock.elapsed);
        return [
          Text(line, style: heading),
          const SizedBox(height: 16),
          LinearProgressIndicator(
            value: part,
            minHeight: 14,
            borderRadius: BorderRadius.circular(7),
          ),
          const SizedBox(height: 16),
          const Text(
            'STOP at the top halts the printer at once.',
            style: TextStyle(fontSize: 18),
          ),
        ];
      }(),
      _Phase.done => [
        Text(widget.done, style: heading),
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
          title: Text(widget.title),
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
