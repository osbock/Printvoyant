// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// The running print, as the U1's print page (PANEL_SPEC §6.2): picture,
/// progress, layer and time left, with Tune, Pause and Cancel under it;
/// Completed and Reprint once it has finished.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/print_files.dart';
import '../../core/printer_control.dart';
import '../../core/printer_driver.dart';
import '../../core/printer_status.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import 'panel_controls.dart';
import 'panel_pages.dart';
import 'panel_orientation.dart';
import 'panel_skip_page.dart';
import 'panel_start_page.dart';
import 'panel_widgets.dart';

class PanelPrintPage extends ConsumerStatefulWidget {
  const PanelPrintPage({super.key, required this.printerId});
  final String printerId;

  @override
  ConsumerState<PanelPrintPage> createState() => _PanelPrintPageState();
}

class _PanelPrintPageState extends ConsumerState<PanelPrintPage> {
  /// The command on its way and the state it was sent from: the buttons wait
  /// until the printer reports another state, since Klipper finishes what it
  /// is doing first.
  JobCommand? _sending;
  PrintState? _sentFrom;
  Timer? _giveUp;

  /// The last refusal, shown above the buttons: a snack bar would cover them.
  String? _error;

  @override
  void dispose() {
    _giveUp?.cancel();
    super.dispose();
  }

  void _settled() {
    _giveUp?.cancel();
    _sending = null;
    _sentFrom = null;
  }

  Future<void> _send(JobCommand command, PrintState from) async {
    final session = ref.read(sessionProvider(widget.printerId));
    if (session == null) return;
    setState(() {
      _error = null;
      _sending = command;
      _sentFrom = from;
    });
    _giveUp?.cancel();
    // The buttons come back if the printer never changes state. Resuming
    // reheats the nozzle first (the U1 lets it cool while paused).
    _giveUp = Timer(const Duration(minutes: 3), () {
      if (mounted) setState(_settled);
    });
    try {
      await session.send(command);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _settled();
        _error =
            'Could not ${command.name}: ${e is StateError ? e.message : e}';
      });
    }
  }

  Future<void> _cancel(PrintState from) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cancel the print?'),
        content: const Text(
          'It can\'t be resumed afterwards.',
          style: TextStyle(fontSize: 22),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Keep printing', style: TextStyle(fontSize: 22)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
              foregroundColor: Theme.of(c).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Cancel print', style: TextStyle(fontSize: 22)),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await _send(JobCommand.cancel, from);
  }

  /// Clears the finished job and goes home, as the U1's Completed.
  Future<void> _completed() async {
    final ok = await sendControl(
      context,
      ref,
      widget.printerId,
      const ClearJob(),
    );
    if (ok && mounted) Navigator.of(context).pop();
  }

  /// The same file with the same toolheads: Print Preferences, then Print.
  Future<void> _reprint(JobInfo job) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Reprint?'),
        content: const Text(
          'It uses the same toolheads and filament.',
          style: TextStyle(fontSize: 22),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel', style: TextStyle(fontSize: 22)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Reprint', style: TextStyle(fontSize: 22)),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    // Back here once it starts: this page then shows the new print.
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PanelPrintPrefsPage(
          printerId: widget.printerId,
          file: PrintFile(
            path: job.filePath ?? job.fileName,
            name: job.fileName,
          ),
          toolMap: job.toolMap ?? const {},
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status =
        ref.watch(statusProvider(widget.printerId)).value ??
        const PrinterStatus.connecting();
    ref.listen(statusProvider(widget.printerId), (_, next) {
      final state = next.value?.state;
      if (_sentFrom != null && state != null && state != _sentFrom) {
        setState(_settled);
      }
    });
    final paused = status.state == PrintState.paused;
    final active = status.hasActiveJob;
    final pauseOff = controlBlocked(
      ref,
      widget.printerId,
      paused ? Capability.resume : Capability.pause,
    );
    final cancelOff = controlBlocked(ref, widget.printerId, Capability.cancel);
    final job = status.job;
    final finished = status.state == PrintState.finished && job != null;
    final completeOff = controlBlocked(
      ref,
      widget.printerId,
      Capability.clearJob,
    );
    final reprintOff = controlBlocked(
      ref,
      widget.printerId,
      Capability.startPrint,
    );
    final busy = _sending != null;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        // The panel opens here during a print, so turning it is here too:
        // at the far side from STOP.
        leadingWidth: 104,
        leading: const Row(children: [BackButton(), OrientationButton()]),
        title: Text(describeState(status).label),
        actions: [EmergencyStopButton(printerId: widget.printerId)],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(
          children: [
            Expanded(child: _JobView(status: status)),
            if (_error ??
                    (active
                        ? pauseOff ?? cancelOff
                        : finished
                        ? completeOff ?? reprintOff
                        : null)
                case final note?)
              Text(
                note,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: _error == null ? null : scheme.error),
              ),
            const SizedBox(height: 12),
            SizedBox(
              height: 72,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // As the U1: only these two once the print is done.
                  if (finished) ...[
                    Expanded(
                      child: _JobButton(
                        icon: Icons.check,
                        label: 'Completed',
                        onPressed: completeOff != null ? null : _completed,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _JobButton(
                        icon: Icons.replay,
                        label: 'Reprint',
                        onPressed: reprintOff != null
                            ? null
                            : () => unawaited(_reprint(job)),
                      ),
                    ),
                  ] else
                    Expanded(
                      child: _JobButton(
                        icon: Icons.tune,
                        label: 'Tune',
                        onPressed: () => unawaited(
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => PanelControlsPage(
                                printerId: widget.printerId,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (active) ...[
                    // As the U1: only with something to skip.
                    if (status.objects.length > 1 &&
                        controlBlocked(
                              ref,
                              widget.printerId,
                              Capability.skipObjects,
                            ) ==
                            null) ...[
                      const SizedBox(width: 12),
                      Expanded(
                        child: _JobButton(
                          icon: Icons.layers_clear,
                          label: 'Skip',
                          onPressed: () =>
                              openSkipObjects(context, widget.printerId),
                        ),
                      ),
                    ],
                    const SizedBox(width: 12),
                    Expanded(
                      child: _JobButton(
                        icon: paused ? Icons.play_arrow : Icons.pause,
                        label: switch (_sending) {
                          JobCommand.pause => 'Pausing…',
                          JobCommand.resume => 'Resuming…',
                          _ => paused ? 'Resume' : 'Pause',
                        },
                        pending:
                            _sending == JobCommand.pause ||
                            _sending == JobCommand.resume,
                        onPressed: busy || pauseOff != null
                            ? null
                            : () => unawaited(
                                _send(
                                  paused ? JobCommand.resume : JobCommand.pause,
                                  status.state,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _JobButton(
                        icon: Icons.close,
                        label: _sending == JobCommand.cancel
                            ? 'Cancelling…'
                            : 'Cancel',
                        danger: true,
                        pending: _sending == JobCommand.cancel,
                        onPressed: busy || cancelOff != null
                            ? null
                            : () => unawaited(_cancel(status.state)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Picture, ring with the percentage, file, layer, time left, temperatures.
class _JobView extends StatelessWidget {
  const _JobView({required this.status});
  final PrinterStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final job = status.job;
    final bold = theme.textTheme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w700,
    );
    final progress = job?.progress;
    final ring = AspectRatio(
      aspectRatio: 1,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: CircularProgressIndicator(
              value: progress ?? 0,
              strokeWidth: 14,
              strokeCap: StrokeCap.round,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(30),
            child: FittedBox(
              child: Text(
                progress == null ? '—' : '${(progress * 100).floor()}%',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
    final picture = job?.thumbnailUrl == null
        ? null
        : AspectRatio(
            aspectRatio: 1,
            child: Image.network(
              job!.thumbnailUrl.toString(),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          );
    final tool = activeTool(status);
    final nozzle = tempById(status, tool?.tempId);
    final bed = tempById(status, 'bed');
    final text = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Text(
              job?.fileName ?? 'No print',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge,
            ),
          ),
          if (job?.currentLayer != null)
            Text(
              'Layer ${job!.currentLayer}'
              '${job.totalLayers == null ? '' : ' of ${job.totalLayers}'}',
              style: bold,
            ),
          if (job?.remaining != null)
            Text('${formatDuration(job!.remaining!)} left', style: bold),
          const SizedBox(height: 8),
          if (nozzle != null)
            Text(
              'Nozzle ${(tool?.index ?? 0) + 1}  ${panelTemp(nozzle)}',
              style: theme.textTheme.titleLarge,
            ),
          if (bed != null)
            Text('Bed  ${panelTemp(bed)}', style: theme.textTheme.titleLarge),
        ],
      ),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, c) {
            if (c.maxWidth >= c.maxHeight) {
              // Squares as tall as the card, but leaving room for the text.
              final side = c.maxHeight.clamp(0.0, c.maxWidth * 0.3);
              return Row(
                children: [
                  if (picture != null) ...[
                    SizedBox(width: side, child: picture),
                    const SizedBox(width: 16),
                  ],
                  SizedBox(width: side, child: ring),
                  const SizedBox(width: 20),
                  Expanded(child: text),
                ],
              );
            }
            return Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      if (picture != null) Expanded(child: picture),
                      Expanded(child: ring),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(child: Center(child: text)),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _JobButton extends StatelessWidget {
  const _JobButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.danger = false,
    this.pending = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool danger;
  final bool pending;

  @override
  Widget build(BuildContext context) => FilledButton.tonal(
    onPressed: onPressed,
    style: danger
        ? FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          )
        : null,
    child: FittedBox(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pending)
            const SizedBox.square(
              dimension: 28,
              child: CircularProgressIndicator(strokeWidth: 3),
            )
          else
            Icon(icon, size: 34),
          const SizedBox(width: 10),
          Text(
            label,
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    ),
  );
}
