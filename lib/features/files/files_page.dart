import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/print_files.dart';
import '../../core/printer_driver.dart';
import '../../core/printer_status.dart';
import '../../state/providers.dart';
import '../../ui/format.dart';

/// Files stored on a printer, one folder at a time (spec §6.3).
class FilesPage extends ConsumerStatefulWidget {
  const FilesPage({super.key, required this.printerId, this.folder = ''});
  final String printerId;
  final String folder;

  @override
  ConsumerState<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends ConsumerState<FilesPage> {
  late Future<List<PrintFile>> _files;
  final _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _files = _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<List<PrintFile>> _load() async {
    final session = ref.read(sessionProvider(widget.printerId));
    if (session == null) throw StateError('Printer removed');
    return session.listFiles(widget.folder);
  }

  Future<void> _refresh() async {
    final f = _load();
    setState(() => _files = f);
    await f.catchError((_) => const <PrintFile>[]);
  }

  Future<void> _open(PrintFile file) async {
    final started = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => file.isFolder
            ? FilesPage(printerId: widget.printerId, folder: file.path)
            : FileDetailPage(printerId: widget.printerId, file: file),
      ),
    );
    // A print was started: go back to the printer.
    if (started == true && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final name = ref.watch(printerConfigProvider(widget.printerId))?.name ?? '';
    final headers = ref.watch(sessionProvider(widget.printerId))?.imageHeaders;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.folder.isEmpty ? 'Files on $name' : widget.folder.split('/').last),
      ),
      body: FutureBuilder<List<PrintFile>>(
        future: _files,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return _Message(
              icon: Icons.error_outline,
              text: '${snap.error}'.replaceFirst('Bad state: ', ''),
              action: TextButton(onPressed: _refresh, child: const Text('Try again')),
            );
          }
          final all = snap.data!;
          final q = _query.toLowerCase();
          final shown = q.isEmpty ? all : all.where((f) => f.name.toLowerCase().contains(q)).toList();
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: shown.length + 1 + (shown.isEmpty ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    child: TextField(
                      controller: _search,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: 'Search ${all.where((f) => !f.isFolder).length} files',
                        border: const OutlineInputBorder(),
                        isDense: true,
                        suffixIcon: _query.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.clear),
                                onPressed: () => setState(() {
                                  _search.clear();
                                  _query = '';
                                }),
                              ),
                      ),
                      onChanged: (v) => setState(() => _query = v.trim()),
                    ),
                  );
                }
                if (shown.isEmpty) {
                  return _Message(
                    icon: Icons.folder_open,
                    text: q.isEmpty ? 'No files here' : 'No files match "$_query"',
                  );
                }
                final f = shown[i - 1];
                return _FileTile(
                  key: ValueKey(f.path),
                  printerId: widget.printerId,
                  file: f,
                  headers: headers,
                  onTap: () => _open(f),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Whether the listing lacks what only reading the file gives (Bambu).
bool _needsDetails(PrintFile f) => !f.isFolder && f.image == null && f.thumbnailUrl == null;

class _FileTile extends ConsumerStatefulWidget {
  const _FileTile({
    super.key,
    required this.printerId,
    required this.file,
    required this.headers,
    required this.onTap,
  });
  final String printerId;
  final PrintFile file;
  final Map<String, String>? headers;
  final VoidCallback onTap;

  @override
  ConsumerState<_FileTile> createState() => _FileTileState();
}

class _FileTileState extends ConsumerState<_FileTile> {
  late PrintFile file = widget.file;

  @override
  void initState() {
    super.initState();
    if (_needsDetails(file)) {
      // One at a time and cached by the driver; fine to ask for each tile.
      ref.read(sessionProvider(widget.printerId))?.fileDetails(file).then((f) {
        if (mounted) setState(() => file = f);
      }, onError: (_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final headers = widget.headers;
    final onTap = widget.onTap;
    final theme = Theme.of(context);
    if (file.isFolder) {
      return ListTile(
        leading: const SizedBox(width: 56, child: Icon(Icons.folder_outlined, size: 32)),
        title: Text(file.name),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      );
    }
    final facts = [
      if (file.estimate != null) formatDuration(file.estimate!),
      if (file.grams != null) formatGrams(file.grams!),
      if (file.modified != null) formatAgo(file.modified!),
    ];
    return ListTile(
      leading: _Thumb(url: file.thumbnailUrl, bytes: file.image, headers: headers, size: 56),
      title: Text(file.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Row(
        children: [
          for (final f in file.filaments.take(8))
            Padding(padding: const EdgeInsets.only(right: 4), child: _Dot(f.colorArgb)),
          if (file.filaments.isNotEmpty) const SizedBox(width: 4),
          Expanded(
            child: Text(
              facts.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
      onTap: onTap,
    );
  }
}

/// One file: preview, details, and Print (spec §6.3).
class FileDetailPage extends ConsumerStatefulWidget {
  const FileDetailPage({super.key, required this.printerId, required this.file});
  final String printerId;
  final PrintFile file;

  @override
  ConsumerState<FileDetailPage> createState() => _FileDetailPageState();
}

class _FileDetailPageState extends ConsumerState<FileDetailPage> {
  bool _starting = false;
  late PrintFile _file = widget.file;
  late bool _loading = _needsDetails(widget.file);

  @override
  void initState() {
    super.initState();
    if (_loading) {
      ref.read(sessionProvider(widget.printerId))?.fileDetails(widget.file).then(
        (f) {
          if (!mounted) return;
          setState(() {
            _file = f;
            _loading = false;
          });
        },
        onError: (_) {
          if (mounted) setState(() => _loading = false);
        },
      );
    }
  }

  static const _canStartFrom = {
    PrintState.idle,
    PrintState.finished,
    PrintState.cancelled,
  };

  Future<void> _print(String printerName, PrinterStatus status) async {
    final file = _file;
    final warnings = filamentWarnings(file.filaments, status.tools);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => _StartDialog(printerName: printerName, file: file, warnings: warnings),
    );
    if (ok != true || !mounted) return;
    final session = ref.read(sessionProvider(widget.printerId));
    if (session == null) return;
    setState(() => _starting = true);
    try {
      await session.startPrint(file);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _starting = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not start: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    final config = ref.watch(printerConfigProvider(widget.printerId));
    final session = ref.watch(sessionProvider(widget.printerId));
    final status = ref.watch(statusProvider(widget.printerId)).value ?? const PrinterStatus.connecting();
    final theme = Theme.of(context);
    final canStart = session?.capabilities.contains(Capability.startPrint) ?? false;
    final ready = status.isOnline && _canStartFrom.contains(status.state);

    final String? why = !canStart
        ? null
        : !(config?.controlsEnabled ?? false)
        ? 'To print from here, turn on Job controls for this printer (Edit).'
        : !status.isOnline
        ? 'The printer is not connected.'
        : !ready
        ? 'The printer is ${describeState(status).label.toLowerCase()}. '
              'It can start a print once it is idle.'
        : null;

    return Scaffold(
      appBar: AppBar(title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Container(
            color: theme.colorScheme.surfaceContainerHighest,
            height: 260,
            alignment: Alignment.center,
            child: _Thumb(url: file.previewUrl, bytes: file.image, headers: session?.imageHeaders, size: 240),
          ),
          if (_loading) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(file.name, style: theme.textTheme.titleMedium),
          ),
          if (file.estimate != null)
            _Fact(Icons.schedule, 'Estimated time', formatDuration(file.estimate!)),
          if (file.grams != null) _Fact(Icons.scale_outlined, 'Filament', formatGrams(file.grams!)),
          if (file.layers != null || file.height != null)
            _Fact(
              Icons.layers_outlined,
              'Layers',
              [
                if (file.layers != null) '${file.layers}',
                if (file.height != null) '${file.height!.toStringAsFixed(1)} mm tall',
              ].join(' · '),
            ),
          if (file.modified != null) _Fact(Icons.history, 'Added', formatAgo(file.modified!)),
          if (file.filaments.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('Filament per tool', style: theme.textTheme.titleSmall),
            ),
            for (final f in file.filaments) _FilamentRow(f, status.tools),
          ],
          const SizedBox(height: 16),
          if (canStart)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: FilledButton.icon(
                onPressed: why != null || _starting || _loading
                    ? null
                    : () => _print(config?.name ?? 'the printer', status),
                icon: _starting
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.play_arrow),
                label: const Text('Print'),
              ),
            ),
          if (why != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(why, style: theme.textTheme.bodySmall),
            ),
        ],
      ),
    );
  }
}

class _StartDialog extends StatefulWidget {
  const _StartDialog({required this.printerName, required this.file, required this.warnings});
  final String printerName;
  final PrintFile file;
  final List<String> warnings;

  @override
  State<_StartDialog> createState() => _StartDialogState();
}

class _StartDialogState extends State<_StartDialog> {
  bool _plateClear = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final est = widget.file.estimate;
    return AlertDialog(
      title: Text('Print on ${widget.printerName}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.file.name + (est == null ? '' : ' (about ${formatDuration(est)})')),
          for (final w in widget.warnings)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber, size: 18, color: theme.colorScheme.error),
                  const SizedBox(width: 6),
                  Expanded(child: Text(w)),
                ],
              ),
            ),
          const SizedBox(height: 8),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('The plate is clear'),
            value: _plateClear,
            onChanged: (v) => setState(() => _plateClear = v ?? false),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Back')),
        FilledButton(
          onPressed: _plateClear ? () => Navigator.pop(context, true) : null,
          child: Text(widget.warnings.isEmpty ? 'Print' : 'Print anyway'),
        ),
      ],
    );
  }
}

class _FilamentRow extends StatelessWidget {
  const _FilamentRow(this.f, this.tools);
  final FileFilament f;
  final List<ToolInfo> tools;

  @override
  Widget build(BuildContext context) {
    final tool = tools.where((t) => t.index == f.tool).firstOrNull;
    final loaded = tool?.filament;
    final warn = filamentWarnings([f], tools);
    final theme = Theme.of(context);
    return ListTile(
      dense: true,
      leading: _Dot(f.colorArgb, size: 20),
      title: Text([
        tool?.displayLabel ?? 'T${f.tool + 1}',
        ?f.type,
        if (f.grams != null) formatGrams(f.grams!),
      ].join(' · ')),
      subtitle: tools.isEmpty
          ? null
          : Row(
              children: [
                Text('Loaded: ', style: theme.textTheme.bodySmall),
                if (loaded != null) ...[
                  _Dot(loaded.colorArgb, size: 12),
                  const SizedBox(width: 4),
                  Text(loaded.type ?? '?', style: theme.textTheme.bodySmall),
                ] else
                  Text('nothing', style: theme.textTheme.bodySmall),
              ],
            ),
      trailing: warn.isEmpty
          ? null
          : Tooltip(
              message: warn.join('\n'),
              child: Icon(Icons.warning_amber, color: theme.colorScheme.error),
            ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.label, this.value);
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => ListTile(
        dense: true,
        leading: Icon(icon),
        title: Text(label),
        trailing: Text(value, style: Theme.of(context).textTheme.bodyLarge),
      );
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.url, this.bytes, required this.headers, required this.size});
  final Uri? url;
  final Uint8List? bytes;
  final Map<String, String>? headers;
  final double size;

  @override
  Widget build(BuildContext context) {
    final placeholder = SizedBox.square(
      dimension: size,
      child: Icon(Icons.insert_drive_file_outlined, size: size / 2, color: Theme.of(context).colorScheme.outline),
    );
    if (bytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.memory(
          bytes!,
          width: size,
          height: size,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => placeholder,
        ),
      );
    }
    if (url == null) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.network(
        url.toString(),
        headers: headers,
        width: size,
        height: size,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.argb, {this.size = 10});
  final int? argb;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: argb == null ? null : Color(argb!),
          border: Border.all(color: Theme.of(context).colorScheme.outline, width: 1),
        ),
      );
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 8),
            Text(text, textAlign: TextAlign.center),
            ?action,
          ],
        ),
      );
}
