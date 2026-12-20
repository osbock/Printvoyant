// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// Filament per toolhead: load, unload and say what is in it, laid out
/// like the U1's Filament, Loading Mode and Unloading Mode pages
/// (PANEL_SPEC §6.2), only bigger.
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

/// Materials and their kinds as the U1's filament editor lists them.
const filamentCatalogue = <String, List<String>>{
  'PLA': [
    '',
    'Basic',
    'Matte',
    'Silk',
    'SnapSpeed',
    'Wood',
    'Translucent',
    'Full Spectrum',
  ],
  'PLA-CF': [''],
  'PETG': ['', 'HF', 'Translucent'],
  'PETG-CF': [''],
  'TPU': ['90A', '95A', '95A HF'],
  'ABS': [''],
  'ASA': [''],
  'PVA': [''],
  'BVOH': [''],
  'EVA': [''],
  'HIPS': [''],
  'PA': [''],
  'PA-CF': [''],
  'PC': [''],
  'PCTG': [''],
  'PE': [''],
  'PE-CF': [''],
  'PHA': [''],
};

const _vendors = ['Generic', 'Snapmaker'];

/// Colours to pick from, each with a name so it is never colour alone.
const filamentColours = <(int, String)>[
  (0xFF000000, 'Black'),
  (0xFFFFFFFF, 'White'),
  (0xFF9E9E9E, 'Grey'),
  (0xFFE72F1D, 'Red'),
  (0xFFFF8F00, 'Orange'),
  (0xFFF4C032, 'Yellow'),
  (0xFF43A047, 'Green'),
  (0xFF1E88E5, 'Blue'),
  (0xFF003776, 'Navy'),
  (0xFF8E24AA, 'Purple'),
  (0xFFD81B60, 'Pink'),
  (0xFF795548, 'Brown'),
  (0xFFD7C9A7, 'Beige'),
  (0xFFB0BEC5, 'Silver'),
];

/// Filament: the four toolheads and the two modes, as on the U1.
class PanelFilamentPage extends ConsumerWidget {
  const PanelFilamentPage({super.key, required this.printerId});
  final String printerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status =
        ref.watch(statusProvider(printerId)).value ??
        const PrinterStatus.connecting();
    final editOff = motionBlocked(ref, printerId, Capability.filamentEdit);
    final feedOff = motionBlocked(
      ref,
      printerId,
      Capability.filamentLoadUnload,
    );
    void open(Widget page) => unawaited(
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
    );
    return _FilamentScaffold(
      printerId: printerId,
      title: 'Filament',
      note: feedOff ?? editOff,
      heads: [
        for (final t in status.tools)
          _Head(printerId: printerId, tool: t, editOff: editOff),
      ],
      bottom: Row(
        children: [
          Expanded(
            child: _ModeButton(
              text: 'Loading Mode',
              onPressed: () =>
                  open(PanelFeedModePage(printerId: printerId, load: true)),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _ModeButton(
              text: 'Unloading Mode',
              onPressed: () =>
                  open(PanelFeedModePage(printerId: printerId, load: false)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Loading Mode or Unloading Mode: tick toolheads, then Load or Unload.
/// In Loading Mode a loaded toolhead says so instead of having a tick.
class PanelFeedModePage extends ConsumerStatefulWidget {
  const PanelFeedModePage({
    super.key,
    required this.printerId,
    required this.load,
  });
  final String printerId;
  final bool load;

  @override
  ConsumerState<PanelFeedModePage> createState() => _FeedModePageState();
}

class _FeedModePageState extends ConsumerState<PanelFeedModePage> {
  final _ticked = <int>{};

  @override
  Widget build(BuildContext context) {
    final status =
        ref.watch(statusProvider(widget.printerId)).value ??
        const PrinterStatus.connecting();
    final feedOff = motionBlocked(
      ref,
      widget.printerId,
      Capability.filamentLoadUnload,
    );
    final editOff = motionBlocked(
      ref,
      widget.printerId,
      Capability.filamentEdit,
    );
    bool tickable(ToolInfo t) => !widget.load || t.loaded != true;
    // A toolhead that got loaded meanwhile can't stay ticked for Load.
    final ticked = [
      for (final t in status.tools)
        if (_ticked.contains(t.index) && tickable(t)) t.index,
    ];
    final what = widget.load ? 'Load' : 'Unload';
    return _FilamentScaffold(
      printerId: widget.printerId,
      title: widget.load ? 'Loading Mode' : 'Unloading Mode',
      note: feedOff,
      heads: [
        for (final t in status.tools)
          _Head(
            printerId: widget.printerId,
            tool: t,
            editOff: editOff,
            selected: ticked.contains(t.index),
            onTap: feedOff == null && tickable(t)
                ? () => setState(
                    () => _ticked.contains(t.index)
                        ? _ticked.remove(t.index)
                        : _ticked.add(t.index),
                  )
                : null,
            footer: tickable(t)
                ? _Tick(on: ticked.contains(t.index))
                : const _LoadedLabel(),
          ),
      ],
      bottom: Row(
        children: [
          if (widget.load)
            Expanded(
              child: Text(
                'Push filament into a feeder and the printer pulls it in '
                'by itself. Then tick that toolhead and press Load.',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            )
          else
            const Spacer(),
          const SizedBox(width: 16),
          SizedBox(
            width: 220,
            height: 56,
            child: FilledButton(
              onPressed: feedOff == null && ticked.isNotEmpty
                  ? () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PanelFeedRunPage(
                            printerId: widget.printerId,
                            tools: ticked,
                            load: widget.load,
                          ),
                        ),
                      );
                      if (mounted) setState(_ticked.clear);
                    }
                  : null,
              child: Text(what, style: const TextStyle(fontSize: 26)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Loading or Unloading, one ticked toolhead after the other, showing what
/// the printer says it is doing. Unloading ends with a reminder to pull the
/// filament out; loading goes back by itself, as on the U1.
class PanelFeedRunPage extends ConsumerStatefulWidget {
  const PanelFeedRunPage({
    super.key,
    required this.printerId,
    required this.tools,
    required this.load,
  });
  final String printerId;
  final List<int> tools;
  final bool load;

  @override
  ConsumerState<PanelFeedRunPage> createState() => _FeedRunPageState();
}

class _FeedRunPageState extends ConsumerState<PanelFeedRunPage> {
  int _at = 0;
  bool _done = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run()));
  }

  Future<void> _run() async {
    for (var i = 0; i < widget.tools.length; i++) {
      if (!mounted) return;
      setState(() => _at = i);
      final t = widget.tools[i];
      final ok = await sendControl(
        context,
        ref,
        widget.printerId,
        widget.load ? LoadFilament(t) : UnloadFilament(t),
      );
      if (!mounted) return;
      if (!ok) {
        setState(() => _failed = true);
        return;
      }
    }
    if (widget.load) {
      Navigator.of(context).pop();
    } else {
      setState(() => _done = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status =
        ref.watch(statusProvider(widget.printerId)).value ??
        const PrinterStatus.connecting();
    final index = widget.tools[_at];
    final tool = status.tools.where((t) => t.index == index).firstOrNull;
    final temp = status.temps
        .where((r) => tool?.tempId != null && r.id == tool!.tempId)
        .firstOrNull;
    final finished = _done || _failed;
    final n = index + 1;
    final (line, showTemp) = finished
        ? (
            _failed
                ? 'Toolhead $n didn\'t finish. Check the printer\'s screen.'
                : 'All toolheads unloaded. Pull the filament out by hand.',
            false,
          )
        : feedStepText(tool?.feedState, n, load: widget.load);
    return PopScope(
      canPop: finished,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: finished,
          title: Text(widget.load ? 'Loading' : 'Unloading'),
          actions: [EmergencyStopButton(printerId: widget.printerId)],
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (tool != null) FilamentDot(tool: tool, size: 88),
                const SizedBox(height: 20),
                Text(
                  line,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (showTemp && temp != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${temp.actual.round()}°C / ${(temp.target ?? 0).round()}°C',
                    style: theme.textTheme.headlineSmall,
                  ),
                ],
                if (widget.tools.length > 1 && !finished) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Toolhead ${_at + 1} of ${widget.tools.length}',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 28),
                if (finished)
                  SizedBox(
                    width: 240,
                    height: 72,
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('OK', style: TextStyle(fontSize: 26)),
                    ),
                  )
                else
                  const SizedBox(
                    width: 360,
                    child: LinearProgressIndicator(minHeight: 8),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the U1's Loading and Unloading pages say for a feeder state, and
/// whether they show the nozzle temperature with it.
(String, bool) feedStepText(String? state, int n, {required bool load}) {
  // Until the printer reports this run, its state is from the last one.
  final mine = state != null && state.startsWith(load ? 'load_' : 'unload_');
  return switch (mine ? state : null) {
    'load_homing' ||
    'load_picking' ||
    'unload_homing' ||
    'unload_picking' => ('Attaching toolhead $n…', false),
    'unload_heating' || 'unload_heat_finish' => ('Nozzle $n heating…', true),
    'unload_doing' => ('Toolhead $n: unloading filament…', false),
    'unload_finish' => ('Toolhead $n unloaded', false),
    'load_feeding' => ('Toolhead $n: feeding filament…', false),
    'load_heating' => ('Toolhead $n: heating nozzle…', true),
    'load_extruding' => ('Extruding from toolhead $n…', false),
    'load_flushing' => ('Toolhead $n: purging old filament…', false),
    'load_finish' => ('Toolhead $n loaded', false),
    final s? when s.endsWith('_fail') => ('Toolhead $n: failed', false),
    _ => ('Starting toolhead $n…', false),
  };
}

class _FilamentScaffold extends StatelessWidget {
  const _FilamentScaffold({
    required this.printerId,
    required this.title,
    required this.note,
    required this.heads,
    required this.bottom,
  });
  final String printerId;
  final String title;
  final String? note;
  final List<Widget> heads;
  final Widget bottom;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [EmergencyStopButton(printerId: printerId)],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        children: [
          if (note case final n?) NotYetNote(n),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, h) in heads.indexed) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: h),
              ],
            ],
          ),
          const SizedBox(height: 12),
          bottom,
        ],
      ),
    );
  }
}

/// One toolhead as the U1 draws it: colour and number, material, pencil.
/// Green outline when ticked; [footer] goes under it.
class _Head extends StatelessWidget {
  const _Head({
    required this.printerId,
    required this.tool,
    required this.editOff,
    this.selected = false,
    this.onTap,
    this.footer,
  });
  final String printerId;
  final ToolInfo tool;
  final String? editOff;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? footer;

  static const tickGreen = Color(0xFF2ECC71);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final f = tool.filament;
    final kind = [
      if ((f?.vendor ?? '').isNotEmpty && f?.vendor != 'Generic') f!.vendor!,
      if ((f?.name ?? '').isNotEmpty) f!.name!,
    ].join(' ');
    return Column(
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: selected
                ? const BorderSide(color: tickGreen, width: 4)
                : BorderSide.none,
          ),
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Column(
                children: [
                  FilamentDot(tool: tool, size: 42),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: EdgeInsets.zero,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      f?.type ?? '—',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 22,
                    child: Text(
                      kind,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    iconSize: 28,
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Edit toolhead ${tool.index + 1} filament',
                    onPressed: editOff == null
                        ? () => unawaited(
                            showDialog<void>(
                              context: context,
                              builder: (_) =>
                                  _EditDialog(printerId: printerId, tool: tool),
                            ),
                          )
                        : null,
                    icon: const Icon(Icons.edit_outlined),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (footer case final w?) ...[
          const SizedBox(height: 4),
          InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: SizedBox(height: 44, child: Center(child: w)),
          ),
        ],
      ],
    );
  }
}

class _Tick extends StatelessWidget {
  const _Tick({required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) => Icon(
    on ? Icons.check_circle : Icons.radio_button_unchecked,
    size: 40,
    color: on ? _Head.tickGreen : Theme.of(context).colorScheme.onSurface,
    semanticLabel: on ? 'Ticked' : 'Not ticked',
  );
}

class _LoadedLabel extends StatelessWidget {
  const _LoadedLabel();

  @override
  Widget build(BuildContext context) => Text(
    'Loaded',
    style: Theme.of(context).textTheme.titleLarge
        ?.copyWith(color: _Head.tickGreen, fontWeight: FontWeight.w700),
  );
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({required this.text, required this.onPressed});
  final String text;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 56,
    child: FilledButton.tonal(
      onPressed: onPressed,
      child: Text(text, style: const TextStyle(fontSize: 26)),
    ),
  );
}

/// Material, kind, brand and colour of one toolhead's filament.
class _EditDialog extends ConsumerStatefulWidget {
  const _EditDialog({required this.printerId, required this.tool});
  final String printerId;
  final ToolInfo tool;

  @override
  ConsumerState<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends ConsumerState<_EditDialog> {
  late String _type = filamentCatalogue.containsKey(widget.tool.filament?.type)
      ? widget.tool.filament!.type!
      : 'PLA';
  late String _subtype = widget.tool.filament?.name ?? '';
  late String _vendor = _vendors.contains(widget.tool.filament?.vendor)
      ? widget.tool.filament!.vendor!
      : 'Generic';
  late int _colour = widget.tool.filament?.colorArgb ?? 0xFFFFFFFF;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kinds = filamentCatalogue[_type]!;
    if (!kinds.contains(_subtype)) _subtype = kinds.first;
    const chipText = TextStyle(fontSize: 18);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text(text, style: theme.textTheme.titleLarge),
    );
    final colours = [
      ...filamentColours,
      if (!filamentColours.any((c) => c.$1 == _colour)) (_colour, 'Current'),
    ];
    return AlertDialog(
      title: Text('Toolhead ${widget.tool.index + 1} filament'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading('Material'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in filamentCatalogue.keys)
                    ChoiceChip(
                      label: Text(t, style: chipText),
                      selected: t == _type,
                      onSelected: (_) => setState(() => _type = t),
                    ),
                ],
              ),
              if (kinds.length > 1 || kinds.first.isNotEmpty) ...[
                heading('Kind'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final k in kinds)
                      ChoiceChip(
                        label: Text(k.isEmpty ? 'Plain' : k, style: chipText),
                        selected: k == _subtype,
                        onSelected: (_) => setState(() => _subtype = k),
                      ),
                  ],
                ),
              ],
              heading('Brand'),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  for (final v in _vendors)
                    ButtonSegment(
                      value: v,
                      label: Text(v, style: chipText),
                    ),
                ],
                selected: {_vendor},
                onSelectionChanged: (v) => setState(() => _vendor = v.single),
              ),
              heading('Colour'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (argb, name) in colours)
                    ChoiceChip(
                      avatar: Container(
                        decoration: BoxDecoration(
                          color: Color(argb),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                      label: Text(name, style: chipText),
                      selected: argb == _colour,
                      onSelected: (_) => setState(() => _colour = argb),
                    ),
                ],
              ),
            ],
          ),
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
            final ok = await sendControl(
              context,
              ref,
              widget.printerId,
              SetFilament(
                widget.tool.index,
                type: _type,
                subtype: _subtype,
                vendor: _vendor,
                colorArgb: _colour,
              ),
            );
            if (ok) navigator.pop();
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
