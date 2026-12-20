// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// Start, as on the U1 (PANEL_SPEC §6.2): the printer's files as a grid of
/// pictures, then Filament Setup (a toolhead for each filament), then Print
/// Preferences and Print.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/file_delete.dart';
import '../../core/print_files.dart';
import '../../core/printer_driver.dart';
import '../../core/printer_status.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';
import '../files/files_page.dart' show FileOutcome, confirmDelete;
import 'panel_controls.dart';
import 'panel_widgets.dart';

const _bigText = TextStyle(fontSize: 22);

/// "star_x12" for star_x12.gcode: the extension says nothing here.
String _shortName(String name) =>
    name.replaceFirst(RegExp(r'\.gcode$', caseSensitive: false), '');

/// Why a print can't be started now, or null if it can.
String? _startBlocked(WidgetRef ref, String printerId) {
  final blocked = controlBlocked(ref, printerId, Capability.startPrint);
  if (blocked != null) return blocked;
  final status = ref.watch(statusProvider(printerId)).value!;
  const ready = {PrintState.idle, PrintState.finished, PrintState.cancelled};
  if (!ready.contains(status.state)) {
    return 'The printer is ${describeState(status).label.toLowerCase()}';
  }
  return null;
}

/// The files in [folder], newest first, as pictures.
class PanelStartPage extends ConsumerStatefulWidget {
  const PanelStartPage({super.key, required this.printerId, this.folder = ''});
  final String printerId;
  final String folder;

  @override
  ConsumerState<PanelStartPage> createState() => _PanelStartPageState();
}

class _PanelStartPageState extends ConsumerState<PanelStartPage> {
  late Future<List<PrintFile>> _files = _load();

  Future<List<PrintFile>> _load() async {
    final session = ref.read(sessionProvider(widget.printerId));
    if (session == null) throw StateError('No printer');
    return session.listFiles(widget.folder);
  }

  Future<void> _refresh() async {
    final f = _load();
    setState(() {
      _files = f;
    });
    await f.catchError((_) => const <PrintFile>[]);
  }

  Future<void> _open(PrintFile file) async {
    final outcome = await Navigator.of(context).push<FileOutcome>(
      MaterialPageRoute(
        builder: (_) => file.isFolder
            ? PanelStartPage(printerId: widget.printerId, folder: file.path)
            : PanelFileSetupPage(printerId: widget.printerId, file: file),
      ),
    );
    if (!mounted) return;
    if (outcome == FileOutcome.started) {
      Navigator.of(context).pop(FileOutcome.started);
    } else if (outcome == FileOutcome.deleted) {
      unawaited(_refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    final headers = ref.watch(sessionProvider(widget.printerId))?.imageHeaders;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.folder.isEmpty ? 'Start' : widget.folder.split('/').last,
        ),
      ),
      body: FutureBuilder<List<PrintFile>>(
        future: _files,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return _Message(
              '${snap.error}'.replaceFirst('Bad state: ', ''),
              action: FilledButton(
                onPressed: _refresh,
                child: const Text('Try again', style: _bigText),
              ),
            );
          }
          // Files first, as on the U1; folders (calibration data, mostly)
          // after them.
          final files = [
            ...snap.data!.where((f) => !f.isFolder),
            ...snap.data!.where((f) => f.isFolder),
          ];
          if (files.isEmpty) return const _Message('No files on the printer');
          return RefreshIndicator(
            onRefresh: _refresh,
            child: GridView.builder(
              padding: const EdgeInsets.all(12),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 230,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.95,
              ),
              itemCount: files.length,
              itemBuilder: (context, i) => _FileTile(
                file: files[i],
                headers: headers,
                onTap: () => _open(files[i]),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _FileTile extends StatelessWidget {
  const _FileTile({
    required this.file,
    required this.headers,
    required this.onTap,
  });
  final PrintFile file;
  final Map<String, String>? headers;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            children: [
              Expanded(
                child: file.isFolder
                    ? Icon(
                        Icons.folder_outlined,
                        size: 80,
                        color: theme.colorScheme.onSurfaceVariant,
                      )
                    : _Picture(url: file.thumbnailUrl, headers: headers),
              ),
              const SizedBox(height: 6),
              Text(
                file.isFolder ? file.name : _shortName(file.name),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (file.estimate case final est?)
                Text(
                  formatDuration(est),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Picture extends StatelessWidget {
  const _Picture({required this.url, required this.headers});
  final Uri? url;
  final Map<String, String>? headers;

  @override
  Widget build(BuildContext context) {
    final none = Icon(
      Icons.insert_drive_file_outlined,
      size: 64,
      color: Theme.of(context).colorScheme.outline,
    );
    if (url == null) return Center(child: none);
    return Image.network(
      url.toString(),
      headers: headers,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => Center(child: none),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, textAlign: TextAlign.center, style: _bigText),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    ),
  );
}

/// One file: its picture, and which toolhead prints each of its filaments.
class PanelFileSetupPage extends ConsumerStatefulWidget {
  const PanelFileSetupPage({
    super.key,
    required this.printerId,
    required this.file,
  });
  final String printerId;
  final PrintFile file;

  @override
  ConsumerState<PanelFileSetupPage> createState() => _FileSetupState();
}

class _FileSetupState extends ConsumerState<PanelFileSetupPage> {
  /// The file's tool → the printer's; each starts on its own number.
  late final Map<int, int> _map = {
    for (final f in widget.file.filaments) f.tool: f.tool,
  };
  bool _deleting = false;

  Future<void> _choose(FileFilament f, List<ToolInfo> tools) async {
    final picked = await showDialog<int>(
      context: context,
      builder: (_) => _ToolheadDialog(
        filament: f,
        tools: tools,
        selected: _map[f.tool] ?? f.tool,
      ),
    );
    if (picked != null && mounted) setState(() => _map[f.tool] = picked);
  }

  Future<void> _delete() async {
    final name = ref.read(printerConfigProvider(widget.printerId))?.name;
    final ok = await confirmDelete(context, name ?? 'the printer', [
      widget.file,
    ]);
    if (ok != true || !mounted) return;
    final session = ref.read(sessionProvider(widget.printerId));
    if (session == null) return;
    setState(() => _deleting = true);
    try {
      await session.deleteFile(widget.file);
      if (mounted) Navigator.of(context).pop(FileOutcome.deleted);
    } catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not delete: ${'$e'.replaceFirst('Bad state: ', '')}',
          ),
        ),
      );
    }
  }

  Future<void> _next() async {
    final outcome = await Navigator.of(context).push<FileOutcome>(
      MaterialPageRoute(
        builder: (_) => PanelPrintPrefsPage(
          printerId: widget.printerId,
          file: widget.file,
          toolMap: Map.of(_map),
        ),
      ),
    );
    if (outcome == FileOutcome.started && mounted) {
      Navigator.of(context).pop(FileOutcome.started);
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final session = ref.watch(sessionProvider(widget.printerId));
    final status =
        ref.watch(statusProvider(widget.printerId)).value ??
        const PrinterStatus.connecting();
    final caps = session?.capabilities ?? const <Capability>{};
    final why = _startBlocked(ref, widget.printerId);
    final canChoose =
        why == null &&
        caps.contains(Capability.printOptions) &&
        status.tools.isNotEmpty;
    final theme = Theme.of(context);

    final picture = Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Expanded(
              child: _Picture(
                url: file.previewUrl ?? file.thumbnailUrl,
                headers: session?.imageHeaders,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _shortName(file.name),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (file.estimate case final est?)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.schedule, size: 22),
                  const SizedBox(width: 6),
                  Text(formatDuration(est), style: theme.textTheme.titleMedium),
                ],
              ),
          ],
        ),
      ),
    );

    final filaments = ListView(
      padding: EdgeInsets.zero,
      children: [
        if (why != null) NotYetNote(why),
        if (file.filaments.isEmpty)
          const NotYetNote('The file doesn\'t say which filaments it uses.'),
        for (final f in file.filaments)
          _FilamentRow(
            filament: f,
            tool: status.tools
                .where((t) => t.index == (_map[f.tool] ?? f.tool))
                .firstOrNull,
            warnings: filamentWarnings([
              FileFilament(
                tool: _map[f.tool] ?? f.tool,
                type: f.type,
                colorArgb: f.colorArgb,
              ),
            ], status.tools),
            onTap: canChoose ? () => _choose(f, status.tools) : null,
          ),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Filament setup'),
        actions: [
          if (caps.contains(Capability.deleteFiles))
            IconButton(
              tooltip: 'Delete',
              iconSize: 30,
              icon: _deleting
                  ? const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    )
                  : const Icon(Icons.delete_outline),
              onPressed:
                  _deleting ||
                      controlBlocked(
                            ref,
                            widget.printerId,
                            Capability.deleteFiles,
                          ) !=
                          null ||
                      isJobFile(file, status)
                  ? null
                  : _delete,
            ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: why == null && !_deleting ? _next : null,
            style: FilledButton.styleFrom(
              minimumSize: const Size(120, 48),
              textStyle: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            child: const Text('Next'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: LayoutBuilder(
          builder: (context, c) => c.maxWidth >= c.maxHeight
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: (c.maxWidth * 0.3).clamp(160, 300),
                      child: picture,
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: filaments),
                  ],
                )
              : Column(
                  children: [
                    SizedBox(height: c.maxHeight * 0.4, child: picture),
                    const SizedBox(height: 12),
                    Expanded(child: filaments),
                  ],
                ),
        ),
      ),
    );
  }
}

/// The file's filament (colour, type, grams) and the toolhead printing it.
class _FilamentRow extends StatelessWidget {
  const _FilamentRow({
    required this.filament,
    required this.tool,
    required this.warnings,
    required this.onTap,
  });
  final FileFilament filament;
  final ToolInfo? tool;
  final List<String> warnings;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final f = filament;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onTap,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 24,
                decoration: BoxDecoration(
                  color: f.colorArgb == null ? null : Color(f.colorArgb!),
                  border: Border(
                    right: BorderSide(color: theme.colorScheme.outline),
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        [
                          f.type ?? 'Filament',
                          if (f.grams != null) formatGrams(f.grams!),
                        ].join('   '),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      for (final w in warnings)
                        Text(
                          w,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    if (tool != null)
                      FilamentDot(tool: tool!, size: 44)
                    else
                      Text('T${f.tool + 1}', style: _bigText),
                    if (onTap != null)
                      const Icon(Icons.chevron_right, size: 32),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Which toolhead prints [filament]: each with what it has loaded.
class _ToolheadDialog extends StatelessWidget {
  const _ToolheadDialog({
    required this.filament,
    required this.tools,
    required this.selected,
  });
  final FileFilament filament;
  final List<ToolInfo> tools;
  final int selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('Toolhead for ${filament.type ?? 'this filament'}'),
      content: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final t in tools)
            Semantics(
              selected: t.index == selected,
              button: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => Navigator.pop(context, t.index),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      width: 3,
                      color: t.index == selected
                          ? theme.colorScheme.primary
                          : Colors.transparent,
                    ),
                  ),
                  child: Column(
                    children: [
                      Text(
                        t.loaded == false ? 'Empty' : t.filament?.type ?? '—',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      FilamentDot(tool: t, size: 56),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel', style: _bigText),
        ),
      ],
    );
  }
}

/// Print Preferences and Print. The plate must be said to be clear first,
/// as everywhere a print starts from this app.
class PanelPrintPrefsPage extends ConsumerStatefulWidget {
  const PanelPrintPrefsPage({
    super.key,
    required this.printerId,
    required this.file,
    this.toolMap = const {},
  });
  final String printerId;
  final PrintFile file;
  final Map<int, int> toolMap;

  @override
  ConsumerState<PanelPrintPrefsPage> createState() => _PrintPrefsState();
}

class _PrintPrefsState extends ConsumerState<PanelPrintPrefsPage> {
  // The U1 screen's own defaults.
  bool _bedLeveling = true;
  bool _timelapse = false;
  bool _plateClear = false;
  bool _starting = false;
  String? _error;

  Future<void> _print(bool withOptions) async {
    final session = ref.read(sessionProvider(widget.printerId));
    if (session == null) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      await session.startPrint(
        widget.file,
        options: withOptions
            ? StartOptions(
                toolMap: widget.toolMap,
                bedLeveling: _bedLeveling,
                timelapse: _timelapse,
              )
            : null,
      );
      if (mounted) Navigator.of(context).pop(FileOutcome.started);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = 'Could not start: ${'$e'.replaceFirst('Bad state: ', '')}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final caps =
        ref.watch(sessionProvider(widget.printerId))?.capabilities ??
        const <Capability>{};
    final options = caps.contains(Capability.printOptions);
    final why = _startBlocked(ref, widget.printerId);
    Widget toggle(String label, bool value, ValueChanged<bool> onChanged) =>
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text(label, style: _bigText),
          value: value,
          onChanged: _starting ? null : onChanged,
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Print preferences')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          if (why != null) NotYetNote(why),
          if (options) ...[
            toggle(
              'Heated bed leveling',
              _bedLeveling,
              (v) => setState(() => _bedLeveling = v),
            ),
            toggle(
              'Time-lapse',
              _timelapse,
              (v) => setState(() => _timelapse = v),
            ),
            const Divider(),
          ],
          toggle(
            'The plate is clear',
            _plateClear,
            (v) => setState(() => _plateClear = v),
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          const SizedBox(height: 12),
          SizedBox(
            height: 72,
            child: FilledButton.icon(
              onPressed: why != null || !_plateClear || _starting
                  ? null
                  : () => _print(options),
              icon: _starting
                  ? const SizedBox.square(
                      dimension: 28,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    )
                  : const Icon(Icons.play_arrow, size: 36),
              label: Text(
                _starting ? 'Starting…' : 'Print',
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
