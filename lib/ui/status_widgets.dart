import 'package:flutter/material.dart';

import '../core/printer_status.dart';
import 'format.dart';

/// Progress bar plus layer / time-left / ETA line.
class JobProgress extends StatelessWidget {
  const JobProgress(this.status, {super.key, this.dense = false});
  final PrinterStatus status;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final job = status.job;
    if (job == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final preparing = status.state == PrintState.preparing;
    final parts = <String>[
      if (preparing) 'Heating and calibrating',
      if (!preparing && job.progress != null) '${(job.progress! * 100).toStringAsFixed(0)}%',
      if (!preparing && job.currentLayer != null && job.totalLayers != null)
        'layer ${job.currentLayer}/${job.totalLayers}',
      if (status.hasActiveJob && job.remaining != null && !preparing)
        '${formatDuration(job.remaining!)} left',
      if (status.hasActiveJob && job.remaining != null && !preparing)
        'done ~${formatClock(context, job.etaFrom(DateTime.now())!)}',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(job.fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: dense ? theme.textTheme.bodyMedium : theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: preparing ? null : job.progress,
          borderRadius: BorderRadius.circular(4),
          minHeight: dense ? 4 : 6,
        ),
        const SizedBox(height: 4),
        Text(parts.join(' · '), style: theme.textTheme.bodySmall),
      ],
    );
  }
}

/// Compact "Tool 1 24° · Bed 55 / 60°" line.
class TempLine extends StatelessWidget {
  const TempLine(this.temps, {super.key});
  final List<TempReading> temps;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 12,
        runSpacing: 4,
        children: [
          for (final t in temps)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(
                t.id == 'bed'
                    ? Icons.border_bottom
                    : t.id == 'chamber'
                        ? Icons.sensor_door_outlined
                        : Icons.whatshot_outlined,
                size: 14,
                color: t.heating ? Theme.of(context).colorScheme.error : null,
              ),
              const SizedBox(width: 2),
              Text('${t.label} ${formatTemp(t)}', style: Theme.of(context).textTheme.bodySmall),
            ]),
        ],
      );
}

/// Toolheads with filament colour swatches (U1).
class ToolStrip extends StatelessWidget {
  const ToolStrip(this.tools, this.temps, {super.key});
  final List<ToolInfo> tools;
  final List<TempReading> temps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        for (final tool in tools)
          Expanded(
            child: Card.outlined(
              color: tool.active ? theme.colorScheme.primaryContainer : null,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: tool.filament?.colorArgb == null
                            ? Colors.transparent
                            : Color(tool.filament!.colorArgb!),
                        border: Border.all(color: theme.colorScheme.outline),
                      ),
                      child: tool.filament?.colorArgb == null
                          ? const Icon(Icons.block, size: 16)
                          : null,
                    ),
                    const SizedBox(height: 4),
                    Text('T${tool.index + 1}', style: theme.textTheme.labelLarge),
                    Text(tool.filament?.type ?? (tool.loaded == false ? 'empty' : '—'),
                        style: theme.textTheme.bodySmall),
                    Text(
                      () {
                        final t = temps.where((t) => t.id == (tool.index == 0 ? 'extruder' : 'extruder${tool.index}'));
                        return t.isEmpty ? '' : formatTemp(t.first);
                      }(),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
