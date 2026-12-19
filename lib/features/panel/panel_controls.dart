// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// Sending controls from the panel (PANEL_SPEC §4, §7): whether a control
/// may be used, sending it with the printer's refusal shown as it is, a
/// pending state with no guessed value, and the dialogs for setting values.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/printer_control.dart';
import '../../core/printer_driver.dart';
import '../../core/printer_status.dart';
import '../../state/providers.dart';

/// Why a control can't be used right now, or null if it can.
String? controlBlocked(WidgetRef ref, String printerId, Capability capability) {
  final config = ref.watch(printerConfigProvider(printerId));
  if (config == null) {
    return 'No printer';
  }
  if (!config.controlsEnabled) {
    return 'Controls are off. Turn them on in Settings.';
  }
  final status = ref.watch(statusProvider(printerId)).value;
  if (status == null || !status.isOnline) {
    return 'The printer is not connected';
  }
  final session = ref.watch(sessionProvider(printerId));
  if (session == null || !session.capabilities.contains(capability)) {
    return 'This printer doesn\'t offer that';
  }
  return null;
}

/// Motion (homing, jogging) only while nothing runs (§7).
String? motionBlocked(WidgetRef ref, String printerId, Capability capability) {
  final blocked = controlBlocked(ref, printerId, capability);
  if (blocked != null) {
    return blocked;
  }
  final status = ref.watch(statusProvider(printerId)).value!;
  if (status.hasActiveJob) {
    return 'Not while printing';
  }
  if (status.state == PrintState.busy) {
    return 'The printer is busy';
  }
  return null;
}

/// Sends [command]; shows the printer's refusal or the error and returns
/// false if it failed.
Future<bool> sendControl(
  BuildContext context,
  WidgetRef ref,
  String printerId,
  ControlCommand command,
) async {
  final session = ref.read(sessionProvider(printerId));
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    if (session == null) {
      throw const ControlRejected('The printer is not connected');
    }
    await session.control(command);
    return true;
  } catch (e) {
    final text = switch (e) {
      ControlRejected(:final message) => message,
      StateError(:final message) => message,
      _ => '$e',
    };
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text, style: const TextStyle(fontSize: 20)),
          duration: const Duration(seconds: 5),
        ),
      );
    return false;
  }
}

/// A big button that shows a spinner while its command is on its way.
class PendingButton extends StatefulWidget {
  const PendingButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.style,
    this.filled = true,
  });

  /// Null disables the button.
  final Future<void> Function()? onPressed;
  final Widget child;
  final ButtonStyle? style;
  final bool filled;

  @override
  State<PendingButton> createState() => _PendingButtonState();
}

class _PendingButtonState extends State<PendingButton> {
  bool _pending = false;

  Future<void> _run() async {
    setState(() => _pending = true);
    try {
      await widget.onPressed!();
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onPressed = widget.onPressed == null || _pending ? null : _run;
    final child = _pending
        ? const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 3),
          )
        : widget.child;
    final style = (widget.style ?? const ButtonStyle()).merge(
      ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(64, 64)),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
      ),
    );
    return widget.filled
        ? FilledButton(onPressed: onPressed, style: style, child: child)
        : OutlinedButton(onPressed: onPressed, style: style, child: child);
  }
}

/// A row of preset values, a big number with − and + to fine-tune, and
/// Set. Closes once the printer accepted the value.
Future<void> showValueDialog({
  required BuildContext context,
  required String title,
  required double initial,
  required List<double> presets,
  required String Function(double) format,
  required double step,
  required double min,
  required double max,
  required Future<bool> Function(double) send,
  String? current,
}) => showDialog<void>(
  context: context,
  builder: (context) => _ValueDialog(
    title: title,
    initial: initial,
    presets: presets,
    format: format,
    step: step,
    min: min,
    max: max,
    send: send,
    current: current,
  ),
);

class _ValueDialog extends StatefulWidget {
  const _ValueDialog({
    required this.title,
    required this.initial,
    required this.presets,
    required this.format,
    required this.step,
    required this.min,
    required this.max,
    required this.send,
    this.current,
  });
  final String title;
  final double initial;
  final List<double> presets;
  final String Function(double) format;
  final double step;
  final double min;
  final double max;
  final Future<bool> Function(double) send;
  final String? current;

  @override
  State<_ValueDialog> createState() => _ValueDialogState();
}

class _ValueDialogState extends State<_ValueDialog> {
  late double _value = widget.initial.clamp(widget.min, widget.max);

  void _set(double v) =>
      setState(() => _value = v.clamp(widget.min, widget.max));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final big = theme.textTheme.displaySmall?.copyWith(
      fontWeight: FontWeight.w800,
    );
    Widget stepButton(IconData icon, double delta) => IconButton.outlined(
      iconSize: 36,
      onPressed: () => _set(_value + delta),
      icon: Icon(icon),
    );
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.current case final c?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text('Now: $c', style: theme.textTheme.titleLarge),
              ),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                for (final p in widget.presets)
                  ChoiceChip(
                    label: Text(
                      widget.format(p),
                      style: const TextStyle(fontSize: 20),
                    ),
                    selected: p == _value,
                    onSelected: (_) => _set(p),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                stepButton(Icons.remove, -widget.step),
                SizedBox(
                  width: 180,
                  child: Text(
                    widget.format(_value),
                    textAlign: TextAlign.center,
                    style: big,
                  ),
                ),
                stepButton(Icons.add, widget.step),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel', style: TextStyle(fontSize: 20)),
        ),
        PendingButton(
          onPressed: () async {
            final navigator = Navigator.of(context);
            if (await widget.send(_value)) navigator.pop();
          },
          child: const Text('Set'),
        ),
      ],
    );
  }
}

/// Target for one heater: Off and common presets, 5° steps.
Future<void> showTargetDialog(
  BuildContext context,
  WidgetRef ref,
  String printerId,
  TempReading reading, {
  required String title,
}) {
  final bed = reading.id == 'bed';
  final max = reading.maxTemp ?? (bed ? 110 : 300);
  return showValueDialog(
    context: context,
    title: title,
    initial: reading.target ?? 0,
    current:
        '${reading.actual.round()}°C, target ${(reading.target ?? 0) > 0 ? '${reading.target!.round()}°C' : 'off'}',
    presets: [
      0,
      ...(bed ? [55, 60, 70, 90, 100] : [200, 215, 220, 240, 250, 260]),
    ].map((e) => e.toDouble()).where((p) => p <= max).toList(),
    format: (v) => v == 0 ? 'Off' : '${v.round()}°C',
    step: 5,
    min: 0,
    max: max,
    send: (v) => sendControl(context, ref, printerId, SetTarget(reading.id, v)),
  );
}

/// A percentage: fans 0–100 %, speed 50–200 %.
Future<void> showPercentDialog(
  BuildContext context, {
  required String title,
  required double initial,
  required List<double> presets,
  required double min,
  required double max,
  required Future<bool> Function(double) send,
  bool zeroIsOff = false,
}) => showValueDialog(
  context: context,
  title: title,
  initial: initial,
  current: zeroIsOff && initial == 0 ? 'Off' : '${(initial * 100).round()}%',
  presets: presets,
  format: (v) => zeroIsOff && v == 0 ? 'Off' : '${(v * 100).round()}%',
  step: 0.05,
  min: min,
  max: max,
  send: send,
);

/// Emergency stop: no confirmation (§7). Afterwards it offers the
/// firmware restart Klipper needs.
class EmergencyStopButton extends ConsumerWidget {
  const EmergencyStopButton({super.key, required this.printerId});
  final String printerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (controlBlocked(ref, printerId, Capability.emergencyStop) != null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFFD50000),
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 52),
          textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
        ),
        icon: const Icon(Icons.dangerous, size: 30),
        label: const Text('STOP'),
        onPressed: () async {
          final stopped = await sendControl(
            context,
            ref,
            printerId,
            const EmergencyStop(),
          );
          if (!stopped) return;
          if (!context.mounted) return;
          await showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Printer stopped'),
              content: const Text(
                'Everything is off. The printer needs a firmware restart before '
                'it can be used again.',
                style: TextStyle(fontSize: 20),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Later', style: TextStyle(fontSize: 20)),
                ),
                PendingButton(
                  onPressed: () async {
                    final navigator = Navigator.of(context);
                    if (await sendControl(
                      context,
                      ref,
                      printerId,
                      const FirmwareRestart(),
                    )) {
                      navigator.pop();
                    }
                  },
                  child: const Text('Restart firmware'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
