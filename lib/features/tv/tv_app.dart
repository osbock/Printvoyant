// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// The Android TV app (`--flavor tv`, spec §6.5): a watch-only wall of
/// printers and cameras, driven with a remote. Printers come from the phone
/// app over the LAN; there is no add/edit form and no job control here.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr/qr.dart';

import '../../core/models.dart';
import '../../core/printer_status.dart';
import '../../core/tv_pairing.dart';
import '../../state/providers.dart';
import '../../ui/camera_view.dart';
import '../../ui/format.dart';
import '../../ui/status_widgets.dart';

/// TV screens lose their edges to overscan: keep content inside this.
const _overscan = EdgeInsets.symmetric(horizontal: 48, vertical: 27);

class TvApp extends StatelessWidget {
  const TvApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFFE0592A);
    return Shortcuts(
      shortcuts: const {
        // Remote centre button and gamepad A press the focused control.
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
      },
      child: MaterialApp(
        title: 'Printvoyant',
        debugShowCheckedModeBanner: false,
        theme: _tvTheme(
          ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark),
        ),
        home: const TvWallPage(),
      ),
    );
  }
}

/// Focus must read from across the room: a bright ring and a stronger tint
/// on the focused button.
ThemeData _tvTheme(ThemeData base) {
  final scheme = base.colorScheme;
  final overlay = WidgetStateProperty.resolveWith<Color?>((s) {
    if (s.contains(WidgetState.focused)) {
      return scheme.onSurface.withValues(alpha: 0.22);
    }
    if (s.contains(WidgetState.pressed)) {
      return scheme.onSurface.withValues(alpha: 0.16);
    }
    return null;
  });
  BorderSide? ring(Set<WidgetState> s) => s.contains(WidgetState.focused)
      ? BorderSide(color: scheme.onSurface, width: 3)
      : null;
  return base.copyWith(
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        overlayColor: overlay,
        side: WidgetStateProperty.resolveWith(ring),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        overlayColor: overlay,
        side: WidgetStateProperty.resolveWith(ring),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        overlayColor: overlay,
        side: WidgetStateProperty.resolveWith(
          (s) => ring(s) ?? BorderSide(color: scheme.outline),
        ),
      ),
    ),
  );
}

class TvWallPage extends ConsumerWidget {
  const TvWallPage({super.key});

  void _pair(BuildContext context) =>
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const TvPairPage()));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final printers = ref.watch(printersProvider);
    final theme = Theme.of(context);
    return Scaffold(
      body: Padding(
        padding: _overscan,
        child: printers.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Could not load printers: $e')),
          data: (list) => list.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.tv,
                        size: 72,
                        color: theme.colorScheme.outline,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'No printers yet',
                        style: theme.textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Send them from Printvoyant on your phone or computer.',
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        autofocus: true,
                        onPressed: () => _pair(context),
                        icon: const Icon(Icons.add_to_queue),
                        label: const Text('Add printers'),
                      ),
                    ],
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text('Printvoyant', style: theme.textTheme.titleLarge),
                        const Spacer(),
                        OutlinedButton.icon(
                          onPressed: () => _pair(context),
                          icon: const Icon(Icons.add_to_queue),
                          label: const Text('Add printers'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(child: _Wall(list)),
                  ],
                ),
        ),
      ),
    );
  }
}

/// All printers on one screen when they fit (up to 9), else a scrolling grid.
class _Wall extends StatelessWidget {
  const _Wall(this.printers);
  final List<PrinterConfig> printers;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final n = printers.length;
      final cols = n <= 1
          ? 1
          : n <= 4
          ? 2
          : 3;
      final rows = (n / cols).ceil();
      const gap = 16.0;
      final w = (c.maxWidth - gap * (cols - 1)) / cols;
      final fitH = (c.maxHeight - gap * (rows - 1)) / rows;
      // 16:9 tiles, shrunk so up to three rows share the screen; more scroll.
      final h = rows <= 3 ? (w * 9 / 16).clamp(0.0, fitH) : w * 9 / 16;
      return GridView.builder(
        clipBehavior: Clip.none,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: gap,
          crossAxisSpacing: gap,
          childAspectRatio: w / h,
        ),
        itemCount: n,
        itemBuilder: (_, i) => _TvPrinterTile(printers[i], autofocus: i == 0),
      );
    },
  );
}

class _TvPrinterTile extends ConsumerStatefulWidget {
  const _TvPrinterTile(this.printer, {this.autofocus = false});
  final PrinterConfig printer;
  final bool autofocus;

  @override
  ConsumerState<_TvPrinterTile> createState() => _TvPrinterTileState();
}

class _TvPrinterTileState extends ConsumerState<_TvPrinterTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.printer;
    final status =
        ref.watch(statusProvider(p.id)).value ??
        const PrinterStatus.connecting();
    final cameras = ref.watch(camerasProvider(p.id)).value ?? const [];
    final theme = Theme.of(context);
    return AnimatedScale(
      scale: _focused ? 1.03 : 1,
      duration: const Duration(milliseconds: 120),
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: _focused ? theme.colorScheme.primary : Colors.transparent,
            width: 4,
          ),
        ),
        child: InkWell(
          autofocus: widget.autofocus,
          onFocusChange: (f) => setState(() => _focused = f),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => TvPrinterPage(printerId: p.id)),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (cameras.isNotEmpty)
                // The camera's own buttons are for touch: keep focus on the tile.
                ExcludeFocus(
                  child: IgnorePointer(
                    child: CameraView(
                      camera: cameras.first,
                      mode: CameraMode.tile,
                      tileInterval: const Duration(seconds: 2),
                      showOverlay: false,
                    ),
                  ),
                )
              else
                Center(
                  child: Icon(
                    Icons.print_outlined,
                    size: 64,
                    color: theme.colorScheme.outline,
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87],
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 32, 16, 12),
                    child: _StatusSummary(name: p.name, status: status),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusSummary extends StatelessWidget {
  const _StatusSummary({required this.name, required this.status});
  final String name;
  final PrinterStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                name,
                style: theme.textTheme.titleLarge,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            StateChip(status),
          ],
        ),
        if (status.job != null) ...[
          const SizedBox(height: 6),
          JobProgress(status, dense: true),
        ] else if (status.message != null) ...[
          const SizedBox(height: 4),
          Text(status.message!, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
        const SizedBox(height: 6),
        TempLine(status.temps),
      ],
    );
  }
}

/// One printer: its camera large, status beside it.
class TvPrinterPage extends ConsumerStatefulWidget {
  const TvPrinterPage({super.key, required this.printerId});
  final String printerId;

  @override
  ConsumerState<TvPrinterPage> createState() => _TvPrinterPageState();
}

class _TvPrinterPageState extends ConsumerState<TvPrinterPage> {
  int _camera = 0;

  Future<void> _remove(PrinterConfig config) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Remove ${config.name} from this TV?'),
        content: const Text('Nothing changes on the printer or on your phone.'),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      Navigator.of(context).pop();
      await ref.read(printersProvider.notifier).remove(config.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.printerId;
    final config = ref.watch(printerConfigProvider(id));
    if (config == null) {
      return const Scaffold(body: Center(child: Text('Printer removed')));
    }
    final status =
        ref.watch(statusProvider(id)).value ?? const PrinterStatus.connecting();
    final cameras = ref.watch(camerasProvider(id)).value ?? const [];
    final cam = _camera.clamp(0, cameras.isEmpty ? 0 : cameras.length - 1);
    final theme = Theme.of(context);
    return Scaffold(
      body: Padding(
        padding: _overscan,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: cameras.isEmpty
                  ? Center(
                      child: Text(
                        'No camera',
                        style: theme.textTheme.titleLarge,
                      ),
                    )
                  : Center(
                      child: AspectRatio(
                        aspectRatio: 16 / 9,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: ExcludeFocus(
                            child: CameraView(
                              key: ValueKey(cameras[cam].id),
                              camera: cameras[cam],
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
            const SizedBox(width: 24),
            SizedBox(
              width: 340,
              child: ListView(
                children: [
                  Text(config.name, style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: StateChip(status),
                  ),
                  const SizedBox(height: 16),
                  if (status.job != null) JobProgress(status),
                  if (status.job?.elapsed != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Printing time ${formatDuration(status.job!.elapsed!)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (status.message != null) ...[
                    const SizedBox(height: 12),
                    Text(status.message!),
                  ],
                  if (status.tools.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    ToolStrip(status.tools, status.temps),
                  ],
                  const SizedBox(height: 20),
                  for (final t in status.temps.where(
                    (t) => !status.tools.any((x) => x.tempId == t.id),
                  ))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(child: Text(t.label)),
                          Text(
                            formatTemp(t),
                            style: theme.textTheme.titleMedium,
                          ),
                        ],
                      ),
                    ),
                  if (cameras.length > 1) ...[
                    const SizedBox(height: 20),
                    for (var i = 0; i < cameras.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: OutlinedButton.icon(
                          autofocus: i == cam,
                          onPressed: () => setState(() => _camera = i),
                          icon: Icon(
                            i == cam
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                          ),
                          label: Text(cameras[i].name),
                        ),
                      ),
                  ],
                  const SizedBox(height: 20),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      autofocus: cameras.length <= 1,
                      onPressed: () => _remove(config),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Remove from this TV'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows the address, code and QR code a phone needs to send printers.
class TvPairPage extends ConsumerStatefulWidget {
  const TvPairPage({super.key});

  @override
  ConsumerState<TvPairPage> createState() => _TvPairPageState();
}

class _TvPairPageState extends ConsumerState<TvPairPage> {
  TvPairServer? _server;
  List<String> _addresses = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final server = await TvPairServer.start(onReceived: _confirm);
      final addresses = await localAddresses();
      if (!mounted) {
        await server.close();
        return;
      }
      setState(() {
        _server = server;
        _addresses = addresses;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not start listening: $e');
    }
  }

  Future<bool> _confirm(List<PrinterConfig> printers) async {
    if (!mounted) return false;
    final existing = {
      for (final p
          in ref.read(printersProvider).value ?? const <PrinterConfig>[])
        p.id,
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          printers.length == 1
              ? 'Add this printer?'
              : 'Add these ${printers.length} printers?',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final p in printers)
              Text(
                '• ${p.name} (${p.host})${existing.contains(p.id) ? ', replaces the one here' : ''}',
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Decline'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;
    final notifier = ref.read(printersProvider.notifier);
    for (final p in printers) {
      await notifier.upsert(p);
    }
    if (mounted) Navigator.of(context).pop();
    return true;
  }

  @override
  void dispose() {
    _server?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = _server;
    final address = _addresses.isEmpty ? null : _addresses.first;
    return Scaffold(
      body: Padding(
        padding: _overscan,
        child: Center(
          child: _error != null
              ? Text(_error!)
              : s == null
              ? const CircularProgressIndicator()
              : address == null
              ? const Text('This TV is not on a network.')
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      color: Colors.white,
                      padding: const EdgeInsets.all(16),
                      child: SizedBox.square(
                        dimension: 260,
                        child: CustomPaint(
                          painter: _QrPainter(
                            pairLink(address, s.port, s.code).toString(),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 48),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Add printers from your phone',
                            style: theme.textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Scan the code with your phone\'s camera. Or, in Printvoyant on your '
                            'phone or computer, choose Send to TV and type:',
                          ),
                          const SizedBox(height: 20),
                          _Big(
                            'Address',
                            [for (final a in _addresses) '$a:${s.port}']
                                .join('\n'),
                          ),
                          const SizedBox(height: 12),
                          _Big('Code', s.code),
                          const SizedBox(height: 20),
                          Text(
                            'The phone and this TV must be on the same network. You\'ll be asked '
                            'here before anything is added.',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 20),
                          OutlinedButton(
                            autofocus: true,
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Done'),
                          ),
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

class _Big extends StatelessWidget {
  const _Big(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelLarge),
      Text(
        value,
        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
          letterSpacing: 2,
        ),
      ),
    ],
  );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.data)
    : _image = QrImage(QrCode(payload: QrPayload.fromString(data)));
  final String data;
  final QrImage _image;

  @override
  void paint(Canvas canvas, Size size) {
    final n = _image.moduleCount;
    final cell = size.width / n;
    final paint = Paint()..color = Colors.black;
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        if (_image.isDark(r, c)) {
          canvas.drawRect(
            Rect.fromLTWH(c * cell, r * cell, cell + 0.5, cell + 0.5),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.data != data;
}
