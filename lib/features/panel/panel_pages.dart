// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// The panel's pages behind home, in the U1's arrangement (PANEL_SPEC §6.2).
/// Controls are sent through panel_controls.dart (PANEL_SPEC §4, §7).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/printer_control.dart';
import '../../core/printer_driver.dart';
import '../../core/printer_status.dart';
import '../../state/providers.dart';
import '../printer_edit/printer_edit_page.dart';
import 'panel_app.dart';
import 'panel_calibration_page.dart';
import 'panel_controls.dart';
import 'panel_widgets.dart';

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
          // On a phone held upright the three names don't fit side by side.
          title: TabBar(
            isScrollable: MediaQuery.sizeOf(context).width < 600,
            tabAlignment: MediaQuery.sizeOf(context).width < 600
                ? TabAlignment.start
                : null,
            tabs: const [
              Tab(height: 52, text: 'Control'),
              Tab(height: 52, text: 'Toolheads'),
              Tab(height: 52, text: 'Movement'),
            ],
          ),
          actions: [EmergencyStopButton(printerId: printerId)],
        ),
        body: TabBarView(
          children: [
            _ControlTab(printerId: printerId, status: status),
            _ToolheadsTab(printerId: printerId, status: status),
            _MovementTab(printerId: printerId, status: status),
          ],
        ),
      ),
    );
  }
}

/// Says why controls can't be used (off in Settings, not connected).
class _BlockedNote extends StatelessWidget {
  const _BlockedNote(this.reason);
  final String? reason;

  @override
  Widget build(BuildContext context) =>
      reason == null ? const SizedBox.shrink() : NotYetNote(reason!);
}

String _percent(double? v) => v == null ? '—' : '${(v * 100).round()}%';

class _ControlTab extends ConsumerWidget {
  const _ControlTab({required this.printerId, required this.status});
  final String printerId;
  final PrinterStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bed = tempById(status, 'bed');
    final tool = activeTool(status);
    // The mounted toolhead's part fan, as the U1's Fan speed card.
    final fan =
        status.fans
            .where(
              (f) =>
                  f.settable &&
                  f.toolTempId != null &&
                  f.toolTempId == (tool?.tempId ?? 'extruder'),
            )
            .firstOrNull ??
        status.fans.where((f) => f.id == 'fan').firstOrNull;
    final tempsOff = controlBlocked(ref, printerId, Capability.setTemps);
    final speedOff = controlBlocked(ref, printerId, Capability.speedFactor);
    final fansOff = controlBlocked(ref, printerId, Capability.fans);
    final lightOff = controlBlocked(ref, printerId, Capability.light);
    final cover = status.topCover;
    final otherFans = status.fans
        .where((f) => f.settable && f.toolTempId == null)
        .where((f) => f.id != cover?.exhaust.id)
        .where((f) => f.id != cover?.recirculation.id)
        .toList();
    final cards = [
      ValueCard(
        icon: Icons.local_fire_department_outlined,
        label: 'Heated bed',
        value: bed == null ? '—' : panelTemp(bed),
        onTap: bed == null || tempsOff != null
            ? null
            : () => showTargetDialog(
                context,
                ref,
                printerId,
                bed,
                title: 'Heated bed',
              ),
      ),
      ValueCard(
        icon: Icons.speed,
        label: 'Printing speed',
        value: _percent(status.speedFactor),
        onTap: speedOff != null || status.speedFactor == null
            ? null
            : () => showPercentDialog(
                context,
                title: 'Printing speed',
                initial: status.speedFactor!,
                // The U1's own steps and highest speed.
                presets: const [0.8, 1.0, 1.2, 1.5],
                min: 0.5,
                max: 1.5,
                send: (v) =>
                    sendControl(context, ref, printerId, SetSpeedFactor(v)),
              ),
      ),
      ValueCard(
        icon: Icons.air,
        label: fan?.toolTempId == null || status.tools.length < 2
            ? 'Fan speed'
            : 'Fan speed, toolhead ${(tool?.index ?? 0) + 1}',
        value: fan == null
            ? '—'
            : (fan.speed == 0 ? 'OFF' : _percent(fan.speed)),
        onTap: fan == null || fansOff != null
            ? null
            : () => _fanDialog(context, ref, fan),
      ),
      ValueCard(
        icon: Icons.lightbulb_outline,
        label: 'LED strip',
        value: switch (status.lightOn) {
          true => 'ON',
          false => 'OFF',
          null => '—',
        },
        trailing: status.lightOn == null || lightOff != null
            ? null
            : Transform.scale(
                scale: 1.3,
                child: Switch(
                  value: status.lightOn!,
                  onChanged: (on) =>
                      sendControl(context, ref, printerId, SetLight(on)),
                ),
              ),
      ),
      for (final f in otherFans)
        ValueCard(
          icon: Icons.wind_power,
          label: f.label,
          value: f.speed == 0 ? 'OFF' : _percent(f.speed),
          onTap: fansOff != null ? null : () => _fanDialog(context, ref, f),
        ),
      if (cover != null)
        ValueCard(
          icon: Icons.roofing,
          label: ['Top cover', ?cover.mode].join(', '),
          value: cover.on ? 'ON' : 'OFF',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PanelTopCoverPage(printerId: printerId),
            ),
          ),
        ),
    ];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _BlockedNote(tempsOff),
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

  Future<void> _fanDialog(
    BuildContext context,
    WidgetRef ref,
    FanReading fan,
  ) => showPercentDialog(
    context,
    title: fan.label,
    initial: fan.speed,
    presets: const [0, 0.25, 0.5, 0.75, 1.0],
    min: 0,
    max: 1,
    zeroIsOff: true,
    send: (v) => sendControl(context, ref, printerId, SetFan(fan.id, v)),
  );
}

/// The top cover's two fans in the U1's 20% steps. A step lights up once
/// the printer reports it.
class PanelTopCoverPage extends ConsumerWidget {
  const PanelTopCoverPage({super.key, required this.printerId});
  final String printerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cover = _status(ref, printerId).topCover;
    final off = controlBlocked(ref, printerId, Capability.fans);
    Widget row(String name, FanReading fan) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$name  ${fan.speed == 0 ? 'Off' : _percent(fan.speed)}',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final p in const [0, 20, 40, 60, 80, 100]) ...[
                if (p > 0) const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 64,
                    child: _StepButton(
                      text: p == 0 ? 'Off' : '$p%',
                      selected: (fan.speed * 100).round() == p,
                      onPressed: off != null
                          ? null
                          : () => sendControl(
                              context,
                              ref,
                              printerId,
                              SetFan(fan.id, p / 100),
                            ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Top cover'),
        actions: [EmergencyStopButton(printerId: printerId)],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        children: [
          _BlockedNote(off),
          if (cover == null)
            const NotYetNote('The printer reports no top cover.')
          else ...[
            if (cover.mode case final mode?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text('Mode: $mode', style: theme.textTheme.titleLarge),
              ),
            row('Exhaust fan', cover.exhaust),
            row('Recirculation fan', cover.recirculation),
          ],
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.text,
    required this.selected,
    required this.onPressed,
  });
  final String text;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    const padding = EdgeInsets.symmetric(horizontal: 4);
    final child = FittedBox(
      child: Text(
        text,
        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
      ),
    );
    return Semantics(
      selected: selected,
      child: selected
          ? FilledButton(
              style: FilledButton.styleFrom(padding: padding),
              onPressed: onPressed,
              child: child,
            )
          : OutlinedButton(
              style: OutlinedButton.styleFrom(padding: padding),
              onPressed: onPressed,
              child: child,
            ),
    );
  }
}

class _ToolheadsTab extends ConsumerStatefulWidget {
  const _ToolheadsTab({required this.printerId, required this.status});
  final String printerId;
  final PrinterStatus status;

  @override
  ConsumerState<_ToolheadsTab> createState() => _ToolheadsTabState();
}

class _ToolheadsTabState extends ConsumerState<_ToolheadsTab> {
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
    final tempsOff = controlBlocked(ref, widget.printerId, Capability.setTemps);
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
                  onTap: nozzle == null || tempsOff != null
                      ? null
                      : () => showTargetDialog(
                          context,
                          ref,
                          widget.printerId,
                          nozzle,
                          title: 'Nozzle ${selected.index + 1}',
                        ),
                ),
                const SizedBox(height: 12),
                ValueCard(
                  icon: Icons.palette_outlined,
                  label: 'Filament',
                  value: selected.filament?.type ?? '—',
                  trailing: FilamentDot(tool: selected, size: 40),
                ),
                _BlockedNote(tempsOff),
                const NotYetNote(
                  'Attach/detach, extrude and retract come in a later step.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Home, jog by a chosen step, motors off. Only while idle (§7).
class _MovementTab extends ConsumerStatefulWidget {
  const _MovementTab({required this.printerId, required this.status});
  final String printerId;
  final PrinterStatus status;

  @override
  ConsumerState<_MovementTab> createState() => _MovementTabState();
}

class _MovementTabState extends ConsumerState<_MovementTab> {
  double _step = 10;

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final theme = Theme.of(context);
    final homeOff = motionBlocked(ref, widget.printerId, Capability.home);
    final jogOff = motionBlocked(ref, widget.printerId, Capability.jog);
    final motorsOff = motionBlocked(
      ref,
      widget.printerId,
      Capability.motorsOff,
    );
    final homed = status.homedAxes ?? '';

    Future<void> send(ControlCommand c) =>
        sendControl(context, ref, widget.printerId, c);

    Widget jog(MotionAxis axis, double sign, String label) => PendingButton(
      onPressed: jogOff != null || !homed.contains(axis.name)
          ? null
          : () => send(Jog(axis, sign * _step)),
      child: Text(label),
    );

    Widget homeButton(String label, Set<MotionAxis> axes) => PendingButton(
      filled: false,
      onPressed: homeOff == null ? () => send(Home(axes)) : null,
      child: Text(label),
    );

    String axisText(int i, String letter) {
      final pos = status.position;
      final value = pos == null ? '—' : pos[i].toStringAsFixed(1);
      return homed.contains(letter.toLowerCase())
          ? '$letter $value'
          : '$letter not homed';
    }

    final readout = Wrap(
      spacing: 28,
      children: [
        for (final (i, l) in [(0, 'X'), (1, 'Y'), (2, 'Z')])
          Text(
            axisText(i, l),
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
      ],
    );

    final steps = SegmentedButton<double>(
      segments: [
        for (final s in const [10.0, 1.0, 0.1])
          ButtonSegment(
            value: s,
            label: Text(
              '$s mm'.replaceFirst('.0 ', ' '),
              style: const TextStyle(fontSize: 20),
            ),
          ),
      ],
      // The filled segment marks the choice; a tick would squeeze the text.
      showSelectedIcon: false,
      selected: {_step},
      onSelectionChanged: (v) => setState(() => _step = v.single),
    );

    // XY as a cross, Z beside it, like the U1's Movement tab.
    final xy = SizedBox(
      width: 240,
      height: 230,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: jog(MotionAxis.y, 1, 'Y+'),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: jog(MotionAxis.y, -1, 'Y−'),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: jog(MotionAxis.x, -1, 'X−'),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: jog(MotionAxis.x, 1, 'X+'),
          ),
        ],
      ),
    );
    final z = SizedBox(
      height: 230,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [jog(MotionAxis.z, 1, 'Z+'), jog(MotionAxis.z, -1, 'Z−')],
      ),
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _BlockedNote(jogOff ?? homeOff),
        readout,
        const SizedBox(height: 16),
        Wrap(
          spacing: 16,
          runSpacing: 24,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            xy,
            z,
            SizedBox(
              width: 300,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  steps,
                  const SizedBox(height: 16),
                  homeButton('Home all', const {}),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final a in MotionAxis.values) ...[
                        if (a != MotionAxis.x) const SizedBox(width: 8),
                        Expanded(child: homeButton(a.name.toUpperCase(), {a})),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  PendingButton(
                    filled: false,
                    onPressed: motorsOff == null
                        ? () => send(const MotorsOff())
                        : null,
                    child: const Text('Motors off'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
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
                SwitchListTile(
                  secondary: const Icon(Icons.tune, size: 30),
                  title: const Text('Allow controls'),
                  subtitle: const Text(
                    'Heat, move, fans, light and emergency stop from this panel',
                  ),
                  value: config?.controlsEnabled ?? false,
                  onChanged: config == null
                      ? null
                      : (on) => ref
                            .read(printersProvider.notifier)
                            .upsert(
                              config.copyWith(
                                settings: {...config.settings, 'controls': on},
                              ),
                            ),
                ),
                ListTile(
                  leading: const Icon(Icons.straighten, size: 30),
                  title: const Text('Device calibration'),
                  trailing: const Icon(Icons.chevron_right, size: 32),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          PanelCalibrationPage(printerId: printerId),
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
