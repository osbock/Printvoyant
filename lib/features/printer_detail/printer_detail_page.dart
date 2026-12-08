import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/printer_status.dart';
import '../../state/providers.dart';
import '../../ui/camera_view.dart';
import '../../ui/format.dart';
import '../../ui/status_widgets.dart';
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
                onFullscreen: () => Navigator.of(context).push(MaterialPageRoute(
                    fullscreenDialog: true,
                    builder: (_) => CameraFullscreenPage(camera: cameras[camIndex]))),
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

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
        child: Text(title, style: Theme.of(context).textTheme.titleSmall),
      );
}
