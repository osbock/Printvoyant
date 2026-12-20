// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// The panel's home screen, arranged like the U1's (PANEL_SPEC §6.2): a top
/// bar of temperatures, three main buttons down the left, the filament
/// slots, and a card with the printer's state and Start. No camera (P5).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/printer_status.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../files/files_page.dart' show FileOutcome;
import 'panel_filament_page.dart';
import 'panel_pages.dart';
import 'panel_print_page.dart';
import 'panel_start_page.dart';
import 'panel_widgets.dart';

class PanelHomePage extends ConsumerStatefulWidget {
  const PanelHomePage({super.key, required this.printerId});
  final String printerId;

  @override
  ConsumerState<PanelHomePage> createState() => _PanelHomePageState();
}

class _PanelHomePageState extends ConsumerState<PanelHomePage> {
  /// The print page opens by itself once per job, as on the U1; going back
  /// to home stays home, also after the connection drops and returns.
  bool _shownJob = false;

  void _openPrint() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PanelPrintPage(printerId: widget.printerId),
    ),
  );

  Future<void> _start() async {
    final outcome = await Navigator.of(context).push<FileOutcome>(
      MaterialPageRoute(
        builder: (_) => PanelStartPage(printerId: widget.printerId),
      ),
    );
    if (outcome != FileOutcome.started || !mounted) return;
    // The job may have shown up while Start was still open: open it now.
    // Otherwise it opens by itself when it does.
    final status = ref.read(statusProvider(widget.printerId)).value;
    if (status != null && status.hasActiveJob) {
      _shownJob = true;
      _openPrint();
    }
  }

  void _onStatus(PrinterStatus status) {
    if (!status.isOnline) return;
    if (!status.hasActiveJob) {
      _shownJob = false;
    } else if (!_shownJob) {
      _shownJob = true;
      // Not over a page someone is using.
      if (ModalRoute.of(context)?.isCurrent ?? false) _openPrint();
    }
  }

  @override
  Widget build(BuildContext context) {
    final printerId = widget.printerId;
    ref.listen(statusProvider(printerId), (_, next) {
      if (next.value case final status?) _onStatus(status);
    });
    final status =
        ref.watch(statusProvider(printerId)).value ??
        const PrinterStatus.connecting();

    void open(Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

    final buttons = [
      PanelMainButton(
        icon: Icons.tune,
        label: 'Controls',
        onTap: () => open(PanelControlsPage(printerId: printerId)),
      ),
      PanelMainButton(
        icon: Icons.settings_outlined,
        label: 'Settings',
        onTap: () => open(PanelSettingsPage(printerId: printerId)),
      ),
      PanelMainButton(
        icon: Icons.inbox_outlined,
        label: 'Messages',
        onTap: () => open(PanelMessagesPage(printerId: printerId)),
      ),
    ];

    final content = Column(
      children: [
        FilamentCard(
          status: status,
          onTap: () => open(PanelFilamentPage(printerId: printerId)),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: _JobCard(status: status, onStart: _start, onOpen: _openPrint),
        ),
      ],
    );

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              PanelTopBar(status: status),
              const SizedBox(height: 12),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    // Landscape as on the U1: buttons down the left. Portrait
                    // (a phone on its side or not): buttons along the bottom.
                    if (c.maxWidth >= c.maxHeight) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: (c.maxWidth * 0.2).clamp(120, 200),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final (i, b) in buttons.indexed) ...[
                                  if (i > 0) const SizedBox(height: 12),
                                  Expanded(child: b),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: content),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        Expanded(child: content),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 110,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final (i, b) in buttons.indexed) ...[
                                if (i > 0) const SizedBox(width: 12),
                                Expanded(child: b),
                              ],
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// State and job, and Start (U1 home's main card).
class _JobCard extends StatelessWidget {
  const _JobCard({
    required this.status,
    required this.onStart,
    required this.onOpen,
  });
  final PrinterStatus status;
  final VoidCallback onStart;

  /// Opens the running print.
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final job = status.job;
    final state = describeState(status);
    final idle = status.isOnline && !status.hasActiveJob;
    // A finished print still opens, for Completed and Reprint.
    final openable =
        status.hasActiveJob ||
        (status.state == PrintState.finished && job != null);
    // Only when the printer can start a print: a greyed-out button is hard
    // to read (§6.0). While one runs the card opens the print page.
    final start = idle
        ? FilledButton(
            onPressed: onStart,
            style: FilledButton.styleFrom(
              minimumSize: const Size(180, 64),
              textStyle: const TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
              ),
            ),
            child: const Text('Start'),
          )
        : null;
    final card = Card(
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, c) {
          // A phone on its side leaves a short card: Start moves up beside
          // the state, and anything that still doesn't fit scrolls.
          final short = c.maxHeight < 220;
          final column = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    state.icon,
                    size: 32,
                    color: theme.colorScheme.onSurface,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      state.label,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (short && start != null) start,
                  if (openable) const Icon(Icons.chevron_right, size: 36),
                ],
              ),
              const SizedBox(height: 12),
              if (status.hasActiveJob && job != null) ...[
                Text(
                  job.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: job.progress,
                  minHeight: 14,
                  borderRadius: BorderRadius.circular(7),
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                ),
                const SizedBox(height: 12),
                Text(
                  [
                    if (job.progress != null)
                      '${(job.progress! * 100).toStringAsFixed(0)}%',
                    if (job.remaining != null)
                      '${formatDuration(job.remaining!)} left',
                  ].join('   '),
                  style: theme.textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ] else if (status.message != null && status.message!.isNotEmpty)
                Text(status.message!, style: theme.textTheme.titleLarge),
              if (!short && start != null) ...[
                const Spacer(),
                Align(alignment: Alignment.bottomRight, child: start),
              ],
            ],
          );
          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (c.maxHeight - 40).clamp(0, double.infinity),
              ),
              child: IntrinsicHeight(child: column),
            ),
          );
        },
      ),
    );
    return openable
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onOpen,
            child: card,
          )
        : card;
  }
}
