import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/printer_driver.dart';
import '../../core/printer_status.dart';
import '../../state/providers.dart';
import '../../ui/camera_view.dart';
import '../../ui/format.dart';
import '../../ui/status_widgets.dart';
import '../files/files_page.dart';
import '../printer_edit/printer_edit_page.dart';

class PrinterDetailPage extends ConsumerStatefulWidget {
  const PrinterDetailPage({super.key, required this.printerId});
  final String printerId;

  @override
  ConsumerState<PrinterDetailPage> createState() => _PrinterDetailPageState();
}

class _PrinterDetailPageState extends ConsumerState<PrinterDetailPage> {
  int _camera = 0;

  @override
  Widget build(BuildContext context) {
    final id = widget.printerId;
    final config = ref.watch(printerConfigProvider(id));
    if (config == null) {
      return const Scaffold(body: Center(child: Text('Printer removed')));
    }
    final status = ref.watch(statusProvider(id)).value ?? const PrinterStatus.connecting();
    final cameras = ref.watch(camerasProvider(id)).value ?? const [];
    final camIndex = _camera.clamp(0, cameras.isEmpty ? 0 : cameras.length - 1);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(config.name),
        actions: [
          Padding(padding: const EdgeInsets.only(right: 8), child: StateChip(status)),
          if (ref.watch(sessionProvider(id))?.capabilities.contains(Capability.files) ?? false)
            IconButton(
              tooltip: 'Files on the printer',
              icon: const Icon(Icons.folder_outlined),
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => FilesPage(printerId: id))),
            ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'edit') {
                await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => PrinterEditPage(existing: config)));
              } else if (v == 'delete') {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (c) => AlertDialog(
                    title: Text('Remove ${config.name}?'),
                    content: const Text(
                        'This removes the printer and its saved login from this phone. '
                        'Nothing changes on the printer.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
                      FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
                    ],
                  ),
                );
                if (ok == true && context.mounted) {
                  Navigator.of(context).pop();
                  await ref.read(printersProvider.notifier).remove(id);
                }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit')),
              PopupMenuItem(value: 'delete', child: Text('Remove')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (cameras.isNotEmpty) ...[
            AspectRatio(
              aspectRatio: 16 / 9,
              child: CameraView(
                key: ValueKey(cameras[camIndex].id),
                camera: cameras[camIndex],
                captureLabel: config.name,
                onFullscreen: () => Navigator.of(context).push(MaterialPageRoute(
                    fullscreenDialog: true,
                    builder: (_) => CameraFullscreenPage(camera: cameras[camIndex], captureLabel: config.name))),
              ),
            ),
            if (cameras.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: SegmentedButton<int>(
                  segments: [
                    for (var i = 0; i < cameras.length; i++)
                      ButtonSegment(value: i, label: Text(cameras[i].name)),
                  ],
                  selected: {camIndex},
                  onSelectionChanged: (s) => setState(() => _camera = s.first),
                ),
              ),
          ],
          if (!status.isOnline)
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(describeState(status).label),
              subtitle: Text(status.message ?? 'Trying to reach ${config.host}…'),
            ),
          if (status.job != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (status.job!.thumbnailUrl != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(
                          status.job!.thumbnailUrl.toString(),
                          headers: ref.watch(sessionProvider(id))?.imageHeaders,
                          width: 72,
                          height: 72,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const SizedBox(width: 72, height: 72),
                        ),
                      ),
                    ),
                  Expanded(child: JobProgress(status)),
                ],
              ),
            ),
          if (config.controlsEnabled && status.isOnline && status.hasActiveJob)
            _JobControls(printerId: id, printerName: config.name, status: status),
          if (status.job?.elapsed != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text('Printing time ${formatDuration(status.job!.elapsed!)}',
                  style: theme.textTheme.bodySmall),
            ),
          if (status.message != null && status.isOnline)
            ListTile(leading: const Icon(Icons.message_outlined), title: Text(status.message!)),
          if (status.tools.isNotEmpty) ...[
            _Section(status.tools.where((t) => t.tempId != null).length > 1 ? 'Toolheads' : 'Filament'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: ToolStrip(status.tools, status.temps),
            ),
          ],
          _Section('Temperatures'),
          for (final t in status.temps.where((t) => !status.tools.any((tool) => tool.tempId == t.id)))
            ListTile(
              dense: true,
              leading: Icon(t.heating ? Icons.whatshot : Icons.thermostat_outlined,
                  color: t.heating ? theme.colorScheme.error : null),
              title: Text(t.label),
              trailing: Text(formatTemp(t), style: theme.textTheme.titleMedium),
            ),
        ],
      ),
    );
  }
}

/// Pause / resume and cancel, each behind a confirmation (R7).
class _JobControls extends ConsumerStatefulWidget {
  const _JobControls({
    required this.printerId,
    required this.printerName,
    required this.status,
  });
  final String printerId;
  final String printerName;
  final PrinterStatus status;

  @override
  ConsumerState<_JobControls> createState() => _JobControlsState();
}

class _JobControlsState extends ConsumerState<_JobControls> {
  /// The command being sent, and the state it was sent from: the buttons
  /// stay disabled until the printer reports a different state.
  JobCommand? _sending;
  PrintState? _sentFrom;

  @override
  void didUpdateWidget(_JobControls old) {
    super.didUpdateWidget(old);
    if (_sentFrom != null && widget.status.state != _sentFrom) {
      _sentFrom = null;
      _sending = null;
    }
  }

  Future<void> _run(JobCommand command) async {
    final file = widget.status.job?.fileName;
    final what = file == null || file.isEmpty ? 'the print' : file;
    final (title, body, action) = switch (command) {
      JobCommand.pause => (
        'Pause ${widget.printerName}?',
        'Pauses $what. The heaters stay on.',
        'Pause',
      ),
      JobCommand.resume => (
        'Resume ${widget.printerName}?',
        'Carries on with $what.',
        'Resume',
      ),
      JobCommand.cancel => (
        'Cancel the print on ${widget.printerName}?',
        'Stops $what for good. It can\'t be resumed.',
        'Cancel print',
      ),
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Back'),
          ),
          FilledButton(
            style: command == JobCommand.cancel
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(c).colorScheme.error,
                    foregroundColor: Theme.of(c).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final session = ref.read(sessionProvider(widget.printerId));
    if (session == null) return;
    setState(() {
      _sending = command;
      _sentFrom = widget.status.state;
    });
    try {
      await session.send(command);
      // Give up waiting for a state change after a while, so the buttons
      // come back if the printer ignored the command.
      Future<void>.delayed(const Duration(seconds: 20), () {
        if (mounted && _sending == command) {
          setState(() {
            _sending = null;
            _sentFrom = null;
          });
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = null;
        _sentFrom = null;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not ${command.name}: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final paused = widget.status.state == PrintState.paused;
    final busy = _sending != null;
    Widget progress() => const SizedBox.square(
      dimension: 18,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
    final error = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: paused
                ? FilledButton.icon(
                    onPressed: busy ? null : () => _run(JobCommand.resume),
                    icon: _sending == JobCommand.resume
                        ? progress()
                        : const Icon(Icons.play_arrow),
                    label: const Text('Resume'),
                  )
                : FilledButton.tonalIcon(
                    onPressed: busy ? null : () => _run(JobCommand.pause),
                    icon: _sending == JobCommand.pause
                        ? progress()
                        : const Icon(Icons.pause),
                    label: const Text('Pause'),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: error,
                side: BorderSide(
                  color: busy ? Theme.of(context).disabledColor : error,
                ),
              ),
              onPressed: busy ? null : () => _run(JobCommand.cancel),
              icon: _sending == JobCommand.cancel
                  ? progress()
                  : const Icon(Icons.stop),
              label: const Text('Cancel'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
        child: Text(title, style: Theme.of(context).textTheme.titleSmall),
      );
}
