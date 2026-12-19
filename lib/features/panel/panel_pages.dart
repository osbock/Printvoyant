// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// The panel's pages behind home, in the U1's arrangement (PANEL_SPEC §6.2).
/// Skeleton: they show the printer's values but send nothing yet; the
/// control commands come with PANEL_SPEC §4 (milestone P-M1).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/printer_status.dart';
import '../../state/providers.dart';
import '../printer_edit/printer_edit_page.dart';
import 'panel_app.dart';
import 'panel_widgets.dart';

const _notYet =
    'Shows the printer\'s values. Changing them comes in the next step.';

PrinterStatus _status(WidgetRef ref, String id) =>
    ref.watch(statusProvider(id)).value ?? const PrinterStatus.connecting();

/// Controls: Control | Toolheads | Movement, as on the U1.
class PanelControlsPage extends ConsumerWidget {
  const PanelControlsPage({super.key, required this.printerId});
  final String printerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = _status(ref, printerId);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 72,
          leading: const BackButton(),
          title: const TabBar(
            tabs: [
              Tab(height: 52, text: 'Control'),
              Tab(height: 52, text: 'Toolheads'),
              Tab(height: 52, text: 'Movement'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _ControlTab(status: status),
            _ToolheadsTab(status: status),
            const _MovementTab(),
          ],
        ),
      ),
    );
  }
}

class _ControlTab extends StatelessWidget {
  const _ControlTab({required this.status});
  final PrinterStatus status;

  @override
  Widget build(BuildContext context) {
    final bed = tempById(status, 'bed');
    final cards = [
      ValueCard(
        icon: Icons.local_fire_department_outlined,
        label: 'Heated bed',
        value: bed == null ? '—' : panelTemp(bed),
      ),
      const ValueCard(icon: Icons.speed, label: 'Printing speed', value: '—'),
      const ValueCard(
        icon: Icons.air,
        label: 'Fan speed',
        value: '—',
      ),
      ValueCard(
        icon: Icons.lightbulb_outline,
        label: 'LED strip',
        value: switch (status.lightOn) {
          true => 'ON',
          false => 'OFF',
          null => '—',
        },
      ),
      const ValueCard(icon: Icons.roofing, label: 'Top cover', value: '—'),
    ];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        const NotYetNote(_notYet),
        LayoutBuilder(
          builder: (context, c) {
            final columns = c.maxWidth > 900 ? 3 : 2;
            final w = (c.maxWidth - 12 * (columns - 1)) / columns;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final card in cards) SizedBox(width: w, child: card),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _ToolheadsTab extends StatefulWidget {
  const _ToolheadsTab({required this.status});
  final PrinterStatus status;

  @override
  State<_ToolheadsTab> createState() => _ToolheadsTabState();
}

class _ToolheadsTabState extends State<_ToolheadsTab> {
  int? _selected;

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final theme = Theme.of(context);
    if (status.tools.isEmpty) {
      return const Center(
        child: NotYetNote('This printer reports no toolheads.'),
      );
    }
    final selected = status.tools.firstWhere(
      (t) => t.index == _selected,
      orElse: () => activeTool(status)!,
    );
    final nozzle = tempById(status, selected.tempId);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 220,
            child: Card(
              child: ListView(
                padding: const EdgeInsets.all(8),
                children: [
                  for (final t in status.tools)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: ListTile(
                        selected: t.index == selected.index,
                        selectedTileColor: theme.colorScheme.primary,
                        selectedColor: theme.colorScheme.onPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        title: Text(
                          'Toolhead ${t.index + 1}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: t.active ? const Text('Mounted') : null,
                        onTap: () => setState(() => _selected = t.index),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ListView(
              children: [
                ValueCard(
                  icon: Icons.thermostat,
                  label: 'Nozzle ${selected.index + 1} temperature',
                  value: nozzle == null ? '—' : panelTemp(nozzle),
                ),
                const SizedBox(height: 12),
                ValueCard(
                  icon: Icons.palette_outlined,
                  label: 'Filament',
                  value: selected.filament?.type ?? '—',
                  trailing: FilamentDot(tool: selected, size: 40),
                ),
                const NotYetNote(
                  'Attach/detach, extrude and retract come in the next step.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MovementTab extends StatelessWidget {
  const _MovementTab();

  @override
  Widget build(BuildContext context) => const Center(
    child: NotYetNote(
      'Jog, home and step size (10 / 1 / 0.1 mm) come in the next step.',
    ),
  );
}

/// Filament slots, bigger, with load and unload to come.
class PanelFilamentPage extends ConsumerWidget {
  const PanelFilamentPage({super.key, required this.printerId});
  final String printerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = _status(ref, printerId);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Filament')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (final t in status.tools)
                Column(
                  children: [
                    FilamentDot(tool: t, size: 72),
                    const SizedBox(height: 8),
                    Text(
                      t.filament?.type ?? '—',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (t.filament?.name case final n?)
                      Text(n, style: theme.textTheme.titleMedium),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 24),
          const NotYetNote(
            'Loading, unloading and editing filament come later.',
          ),
        ],
      ),
    );
  }
}

/// The panel's own settings. The U1's printer-setup pages (Wi-Fi, account,
/// factory reset...) stay on the printer's screen (PANEL_SPEC §6.3).
class PanelSettingsPage extends ConsumerWidget {
  const PanelSettingsPage({super.key, required this.printerId});
  final String printerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(printerConfigProvider(printerId));
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.print_outlined, size: 30),
                  title: const Text('Printer'),
                  subtitle: Text(
                    config?.name ?? '—',
                    style: const TextStyle(fontSize: 18),
                  ),
                  trailing: const Icon(Icons.chevron_right, size: 32),
                  onTap: config == null
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PrinterEditPage(existing: config),
                          ),
                        ),
                ),
                ListTile(
                  leading: const Icon(Icons.swap_horiz, size: 30),
                  title: const Text('Use a different printer'),
                  trailing: const Icon(Icons.chevron_right, size: 32),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const PanelSetupPage(canGoBack: true),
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

/// The U1's Device Assistant: the printer's messages.
class PanelMessagesPage extends ConsumerWidget {
  const PanelMessagesPage({super.key, required this.printerId});
  final String printerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = _status(ref, printerId);
    final theme = Theme.of(context);
    final message = status.message;
    return Scaffold(
      appBar: AppBar(title: const Text('Messages')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                message == null || message.isEmpty
                    ? Icons.inbox_outlined
                    : Icons.info_outline,
                size: 72,
              ),
              const SizedBox(height: 16),
              Text(
                message == null || message.isEmpty
                    ? 'No new messages. All systems normal.'
                    : message,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
