import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../core/printer_status.dart';
import '../../state/providers.dart';
import '../../ui/camera_view.dart';
import '../../ui/format.dart';
import '../../ui/status_widgets.dart';
import '../about/about_page.dart';
import '../printer_detail/printer_detail_page.dart';
import '../printer_edit/printer_edit_page.dart';
import '../send_to_tv/send_to_tv_page.dart';

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final printers = ref.watch(printersProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Printvoyant'),
        actions: [
          if (printers.value?.isNotEmpty ?? false)
            IconButton(
              tooltip: 'Send printers to a TV',
              icon: const Icon(Icons.tv),
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const SendToTvPage())),
            ),
          IconButton(
            tooltip: 'About',
            icon: const Icon(Icons.info_outline),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const AboutPage())),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const PrinterEditPage())),
        icon: const Icon(Icons.add),
        label: const Text('Add printer'),
      ),
      body: printers.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Could not load printers: $e')),
        data: (list) => list.isEmpty
            ? const _EmptyState()
            : LayoutBuilder(
                builder: (context, c) {
                  final columns = (c.maxWidth / 420).floor().clamp(1, 4);
                  // Rows of cards sized to their content: a printer without a
                  // camera gets a short card instead of an empty video box.
                  final rows = [
                    for (var i = 0; i < list.length; i += columns)
                      list.sublist(i, (i + columns).clamp(0, list.length)),
                  ];
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (_, r) => Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var j = 0; j < columns; j++) ...[
                          if (j > 0) const SizedBox(width: 12),
                          Expanded(
                            child: j < rows[r].length
                                ? PrinterCard(printer: rows[r][j])
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.print_outlined, size: 64, color: Theme.of(context).colorScheme.outline),
              const SizedBox(height: 16),
              Text('No printers yet', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              const Text(
                'Add a printer to watch its jobs and camera. This device needs to reach '
                'the printer: the same Wi-Fi, or a VPN such as Tailscale when you are away.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
}

class PrinterCard extends ConsumerWidget {
  const PrinterCard({super.key, required this.printer});
  final PrinterConfig printer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(statusProvider(printer.id)).value ?? const PrinterStatus.connecting();
    final cameras = ref.watch(camerasProvider(printer.id)).value ?? const [];
    final theme = Theme.of(context);

    return Card.filled(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => PrinterDetailPage(printerId: printer.id))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (cameras.isNotEmpty)
              AspectRatio(
                aspectRatio: 16 / 9,
                child: CameraView(camera: cameras.first, mode: CameraMode.tile),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(
                      child: Text(printer.name,
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                    StateChip(status),
                  ]),
                  const SizedBox(height: 8),
                  if (status.job != null) JobProgress(status, dense: true),
                  if (status.job == null && status.message != null)
                    Text(status.message!, maxLines: 2, style: theme.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  TempLine(status.temps),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
