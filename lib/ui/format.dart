import 'package:flutter/material.dart';

import '../core/printer_status.dart';

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
  final s = d.inSeconds.remainder(60);
  if (m > 0) return s == 0 ? '${m}m' : '${m}m ${s.toString().padLeft(2, '0')}s';
  return '${s}s';
}

String formatGrams(double g) => g < 10 ? '${g.toStringAsFixed(1)} g' : '${g.round()} g';

/// "just now", "5 min ago", "3 h ago", "2 days ago", then the date.
String formatAgo(DateTime t, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  if (d.inDays == 1) return 'yesterday';
  if (d.inDays < 30) return '${d.inDays} days ago';
  return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}

String formatClock(BuildContext context, DateTime t) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(t),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

String formatTemp(TempReading t) {
  final a = t.actual.toStringAsFixed(0);
  return t.heating ? '$a / ${t.target!.toStringAsFixed(0)}°' : '$a°';
}

({String label, IconData icon, Color Function(ColorScheme) color}) describeState(
    PrinterStatus s) {
  switch (s.connection) {
    case PrinterConnection.connecting:
      return (label: 'Connecting', icon: Icons.sync, color: (c) => c.outline);
    case PrinterConnection.offline:
      return (label: 'Offline', icon: Icons.cloud_off_outlined, color: (c) => c.outline);
    case PrinterConnection.authError:
      return (label: 'Login needed', icon: Icons.lock_outline, color: (c) => c.error);
    case PrinterConnection.error:
      return (label: 'Error', icon: Icons.error_outline, color: (c) => c.error);
    case PrinterConnection.online:
      break;
  }
  return switch (s.state) {
    PrintState.idle => (label: 'Idle', icon: Icons.check_circle_outline, color: (c) => c.secondary),
    PrintState.preparing => (label: 'Preparing', icon: Icons.hourglass_top, color: (c) => c.tertiary),
    PrintState.printing => (label: 'Printing', icon: Icons.print_outlined, color: (c) => c.primary),
    PrintState.paused => (label: 'Paused', icon: Icons.pause_circle_outline, color: (c) => c.tertiary),
    PrintState.finished => (label: 'Finished', icon: Icons.task_alt, color: (c) => c.secondary),
    PrintState.cancelled => (label: 'Cancelled', icon: Icons.cancel_outlined, color: (c) => c.outline),
    PrintState.error => (label: 'Error', icon: Icons.error_outline, color: (c) => c.error),
    PrintState.busy => (label: 'Busy', icon: Icons.more_horiz, color: (c) => c.outline),
    PrintState.unknown => (label: 'Unknown', icon: Icons.help_outline, color: (c) => c.outline),
  };
}

class StateChip extends StatelessWidget {
  const StateChip(this.status, {super.key});
  final PrinterStatus status;

  @override
  Widget build(BuildContext context) {
    final d = describeState(status);
    final color = d.color(Theme.of(context).colorScheme);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(d.icon, size: 16, color: color),
        const SizedBox(width: 4),
        Text(d.label, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
      ],
    );
  }
}
