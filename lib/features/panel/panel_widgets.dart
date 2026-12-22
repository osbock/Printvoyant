// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// Building blocks for the panel's pages, sized and coloured to read from
/// standing height (PANEL_SPEC §6.0).
library;

import 'package:flutter/material.dart';

import '../../core/printer_status.dart';
import 'panel_orientation.dart';

/// `23°C`, or `58 / 60°C` (actual / target) while heating. Plain ASCII
/// and the degree sign only: an arrow is missing from some fonts.
String panelTemp(TempReading t) {
  final a = t.actual.toStringAsFixed(0);
  return t.heating ? '$a / ${t.target!.toStringAsFixed(0)}°C' : '$a°C';
}

TempReading? tempById(PrinterStatus s, String? id) =>
    id == null ? null : s.temps.where((t) => t.id == id).firstOrNull;

/// The mounted (active) tool, or the first.
ToolInfo? activeTool(PrinterStatus s) =>
    s.tools.where((t) => t.active).firstOrNull ?? s.tools.firstOrNull;

/// The U1's top bar: the mounted toolhead's temperature (tap for all of
/// them), bed, chamber, and whether the printer is connected; then the
/// panel's own button to turn the screen.
class PanelTopBar extends StatelessWidget {
  const PanelTopBar({super.key, required this.status});
  final PrinterStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tool = activeTool(status);
    final nozzle =
        tempById(status, tool?.tempId) ??
        status.temps
            .where(
              (t) => t.id.startsWith('extruder') || t.id.startsWith('nozzle'),
            )
            .firstOrNull;
    final bed = tempById(status, 'bed');
    final chamber = tempById(status, 'chamber');
    final style = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w700,
    );

    // Words, not the U1's small icons: they read at a glance (§6.0).
    Widget item(String label, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: theme.textTheme.titleMedium),
        const SizedBox(width: 8),
        Text(text, style: style),
      ],
    );

    return SizedBox(
      height: 56,
      child: Row(
        children: [
          // On narrow screens the temperatures shrink together rather than
          // push the connection label off the edge.
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (nozzle != null)
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: status.tools.length > 1
                          ? () => _showTools(context)
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (tool != null) ToolBadge(tool: tool),
                            const SizedBox(width: 8),
                            Text(panelTemp(nozzle), style: style),
                            if (status.tools.length > 1)
                              const Icon(Icons.expand_more, size: 32),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(width: 20),
                  if (bed != null) item('Bed', panelTemp(bed)),
                  const SizedBox(width: 20),
                  if (chamber != null) item('Chamber', panelTemp(chamber)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          ConnectionLabel(status: status),
          const OrientationButton(),
        ],
      ),
    );
  }

  /// Every toolhead's temperature, the mounted one marked.
  void _showTools(BuildContext context) {
    final theme = Theme.of(context);
    showDialog<void>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Toolheads'),
        children: [
          for (final t in status.tools)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              child: Row(
                children: [
                  ToolBadge(tool: t),
                  const SizedBox(width: 16),
                  Text(switch (tempById(status, t.tempId)) {
                    final r? => panelTemp(r),
                    null => '—',
                  }, style: theme.textTheme.titleLarge),
                  const SizedBox(width: 16),
                  if (t.active)
                    Text(
                      'Mounted',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w700,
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

/// A toolhead's number in a box; filled when it is the mounted one.
class ToolBadge extends StatelessWidget {
  const ToolBadge({super.key, required this.tool});
  final ToolInfo tool;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tool.active ? scheme.onSurface : Colors.transparent,
        border: Border.all(color: scheme.onSurface, width: 2),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '${tool.index + 1}',
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w800,
          color: tool.active ? scheme.surface : scheme.onSurface,
        ),
      ),
    );
  }
}

/// "Online" / "Offline" in words with an icon, never colour alone.
class ConnectionLabel extends StatelessWidget {
  const ConnectionLabel({super.key, required this.status});
  final PrinterStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, text, color) = switch (status.connection) {
      PrinterConnection.online => (
        Icons.wifi,
        'Online',
        theme.colorScheme.onSurface,
      ),
      PrinterConnection.connecting => (
        Icons.sync,
        'Connecting',
        theme.colorScheme.onSurface,
      ),
      PrinterConnection.offline => (
        Icons.wifi_off,
        'Offline',
        theme.colorScheme.error,
      ),
      PrinterConnection.authError => (
        Icons.lock_outline,
        'Login failed',
        theme.colorScheme.error,
      ),
      PrinterConnection.error => (
        Icons.error_outline,
        'Error',
        theme.colorScheme.error,
      ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 28, color: color),
        const SizedBox(width: 6),
        Text(
          text,
          style: theme.textTheme.titleMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

/// One of the three big buttons down the left of home. The U1 shows only
/// an icon; the panel adds the word so it reads at a glance.
class PanelMainButton extends StatelessWidget {
  const PanelMainButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 44),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A filament colour with a contrasting ring, so white, black and dark
/// filaments all show (§6.0), and the slot number on it.
class FilamentDot extends StatelessWidget {
  const FilamentDot({super.key, required this.tool, this.size = 48});
  final ToolInfo tool;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final argb = tool.filament?.colorArgb;
    final fill = argb == null ? Colors.transparent : Color(argb);
    final onFill = argb == null
        ? scheme.onSurface
        : (ThemeData.estimateBrightnessForColor(fill) == Brightness.dark
              ? Colors.white
              : Colors.black);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        shape: BoxShape.circle,
        border: Border.all(color: scheme.onSurface, width: 2.5),
      ),
      child: Text(
        '${tool.index + 1}',
        style: TextStyle(
          fontSize: size * 0.45,
          fontWeight: FontWeight.w800,
          color: onFill,
        ),
      ),
    );
  }
}

/// The filament slots across the top of home: material over colour.
class FilamentCard extends StatelessWidget {
  const FilamentCard({super.key, required this.status, required this.onTap});
  final PrinterStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (status.tools.isEmpty) return const SizedBox.shrink();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (final t in status.tools)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      t.filament?.type ?? '—',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    FilamentDot(tool: t),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A card with an icon, a label and a big value, like the U1's Control
/// grid; a chevron when it opens a page.
class ValueCard extends StatelessWidget {
  const ValueCard({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.onTap,
    this.trailing,
  });
  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 30),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  ?trailing,
                  if (trailing == null && onTap != null)
                    const Icon(Icons.chevron_right, size: 32),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                value,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Said plainly on pages whose controls are not wired up yet.
class NotYetNote extends StatelessWidget {
  const NotYetNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Icon(
            Icons.construction,
            size: 28,
            color: theme.colorScheme.secondary,
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: theme.textTheme.titleMedium)),
        ],
      ),
    );
  }
}
