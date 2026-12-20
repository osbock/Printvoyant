// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// Skip Objects, as on the U1 (PANEL_SPEC §6.2): a map of the print's
/// objects and a list to tick, then Skip.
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

const _bigText = TextStyle(fontSize: 22);

class PanelSkipObjectsPage extends ConsumerStatefulWidget {
  const PanelSkipObjectsPage({super.key, required this.printerId});
  final String printerId;

  @override
  ConsumerState<PanelSkipObjectsPage> createState() => _SkipState();
}

class _SkipState extends ConsumerState<PanelSkipObjectsPage> {
  final _picked = <String>{};
  bool _sending = false;

  void _toggle(PrintObject o) {
    if (o.skipped) return;
    setState(
      () => _picked.contains(o.name)
          ? _picked.remove(o.name)
          : _picked.add(o.name),
    );
  }

  Future<void> _skip(List<PrintObject> objects) async {
    final names = [
      for (final o in objects)
        if (_picked.contains(o.name) && !o.skipped) o.name,
    ];
    if (names.isEmpty) return;
    final left = objects.where((o) => !o.skipped).length - names.length;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          names.length == 1
              ? 'Skip this object?'
              : 'Skip ${names.length} objects?',
        ),
        content: Text(
          left == 0
              ? 'That is every object left: nothing more will be printed. '
                    'This can\'t be undone.'
              : 'The rest of the print goes on without '
                    '${names.length == 1 ? 'it' : 'them'}. This can\'t be undone.',
          style: _bigText,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Keep printing', style: _bigText),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
              foregroundColor: Theme.of(c).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Skip', style: _bigText),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => _sending = true);
    final ok = await sendControl(
      context,
      ref,
      widget.printerId,
      SkipObjects(names),
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (ok) _picked.removeAll(names);
    });
  }

  @override
  Widget build(BuildContext context) {
    final status =
        ref.watch(statusProvider(widget.printerId)).value ??
        const PrinterStatus.connecting();
    final objects = status.objects;
    final blocked =
        controlBlocked(ref, widget.printerId, Capability.skipObjects) ??
        (status.hasActiveJob ? null : 'Only while printing');
    final off = blocked != null || _sending;
    final count = _picked
        .where((n) => objects.any((o) => o.name == n && !o.skipped))
        .length;

    final list = ListView(
      padding: EdgeInsets.zero,
      children: [
        if (blocked != null) NotYetNote(blocked),
        if (objects.isEmpty)
          const NotYetNote('This print has no objects to skip.'),
        for (final (i, o) in objects.indexed)
          _ObjectRow(
            number: i + 1,
            object: o,
            picked: _picked.contains(o.name),
            onTap: off || o.skipped ? null : () => _toggle(o),
          ),
      ],
    );
    final map = Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: _ObjectMap(
          objects: objects,
          // A copy: the painter compares it with the last one.
          picked: Set.of(_picked),
          onTap: off ? null : _toggle,
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Skip objects'),
        actions: [
          FilledButton(
            onPressed: off || count == 0 ? null : () => _skip(objects),
            style: FilledButton.styleFrom(
              minimumSize: const Size(120, 48),
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
              textStyle: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            child: Text(count == 0 ? 'Skip' : 'Skip $count'),
          ),
          const SizedBox(width: 8),
          EmergencyStopButton(printerId: widget.printerId),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: LayoutBuilder(
          builder: (context, c) => c.maxWidth >= c.maxHeight
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: c.maxHeight, child: map),
                    const SizedBox(width: 12),
                    Expanded(child: list),
                  ],
                )
              : Column(
                  children: [
                    SizedBox(height: c.maxWidth, child: map),
                    const SizedBox(height: 12),
                    Expanded(child: list),
                  ],
                ),
        ),
      ),
    );
  }
}

class _ObjectRow extends StatelessWidget {
  const _ObjectRow({
    required this.number,
    required this.object,
    required this.picked,
    required this.onTap,
  });
  final int number;
  final PrintObject object;
  final bool picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final o = object;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              _Number(number, skipped: o.skipped, picked: picked),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      o.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        decoration: o.skipped
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    if (o.skipped || o.current)
                      Text(
                        o.skipped ? 'Skipped' : 'Printing now',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (!o.skipped)
                Transform.scale(
                  scale: 1.5,
                  child: Checkbox(
                    value: picked,
                    onChanged: onTap == null ? null : (_) => onTap!(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The object's number, as on the map: red when ticked, grey when skipped.
class _Number extends StatelessWidget {
  const _Number(this.n, {required this.skipped, required this.picked});
  final int n;
  final bool skipped;
  final bool picked;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = picked
        ? scheme.error
        : skipped
        ? scheme.surfaceContainerHighest
        : scheme.primary;
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
      child: Text(
        '$n',
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w800,
          color: picked
              ? scheme.onError
              : skipped
              ? scheme.onSurfaceVariant
              : scheme.onPrimary,
        ),
      ),
    );
  }
}

/// The objects' outlines from above, numbered; a tap picks the object
/// under it (or the nearest).
class _ObjectMap extends StatelessWidget {
  const _ObjectMap({
    required this.objects,
    required this.picked,
    required this.onTap,
  });
  final List<PrintObject> objects;
  final Set<String> picked;
  final ValueChanged<PrintObject>? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, c) {
        final view = _View.of(objects, c.biggest);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: onTap == null || view == null
              ? null
              : (d) {
                  final hit = view.nearest(objects, d.localPosition);
                  if (hit != null) onTap!(hit);
                },
          child: CustomPaint(
            key: const Key('skip-map'),
            size: c.biggest,
            painter: _MapPainter(
              objects: objects,
              picked: picked,
              view: view,
              colors: scheme,
            ),
          ),
        );
      },
    );
  }
}

/// Bed mm → pixels, fitting every object with a margin. Y up, as on the bed
/// seen from the front.
class _View {
  _View(this.minX, this.minY, this.scale, this.height);
  final double minX, minY, scale;
  final double height;

  static _View? of(List<PrintObject> objects, Size size) {
    final pts = [
      for (final o in objects) ...[...o.outline, ?o.center],
    ];
    if (pts.isEmpty || size.isEmpty) return null;
    var (minX, minY) = pts.first;
    var (maxX, maxY) = pts.first;
    for (final (x, y) in pts) {
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
    }
    // At least 40 mm across, so one small object isn't blown up.
    final w = (maxX - minX).clamp(40.0, double.infinity);
    final h = (maxY - minY).clamp(40.0, double.infinity);
    final cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;
    final scale = (size.width / (w * 1.2)) < (size.height / (h * 1.2))
        ? size.width / (w * 1.2)
        : size.height / (h * 1.2);
    final x0 = cx - size.width / scale / 2;
    final y0 = cy - size.height / scale / 2;
    return _View(x0, y0, scale, size.height);
  }

  Offset at((double, double) p) =>
      Offset((p.$1 - minX) * scale, height - (p.$2 - minY) * scale);

  PrintObject? nearest(List<PrintObject> objects, Offset tap) {
    PrintObject? best;
    var bestD = double.infinity;
    for (final o in objects) {
      if (o.skipped) continue;
      final path = _path(o);
      if (path != null && path.contains(tap)) return o;
      final c = o.center;
      if (c == null) continue;
      final d = (at(c) - tap).distance;
      if (d < bestD) {
        bestD = d;
        best = o;
      }
    }
    // Only near misses: a tap on empty space picks nothing.
    return bestD < 60 ? best : null;
  }

  Path? _path(PrintObject o) {
    if (o.outline.length < 3) return null;
    return Path()..addPolygon([for (final p in o.outline) at(p)], true);
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter({
    required this.objects,
    required this.picked,
    required this.view,
    required this.colors,
  });
  final List<PrintObject> objects;
  final Set<String> picked;
  final _View? view;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final v = view;
    if (v == null) return;
    for (final (i, o) in objects.indexed) {
      final isPicked = picked.contains(o.name) && !o.skipped;
      final color = isPicked
          ? colors.error
          : o.skipped
          ? colors.outline
          : colors.primary;
      final path = v._path(o);
      if (path != null) {
        canvas.drawPath(
          path,
          Paint()..color = color.withValues(alpha: o.skipped ? 0.15 : 0.35),
        );
        canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = o.current ? 4 : 2,
        );
      }
      final c = o.center;
      if (c == null) continue;
      final at = v.at(c);
      canvas.drawCircle(at, 17, Paint()..color = color);
      final text = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: isPicked
                ? colors.onError
                : o.skipped
                ? colors.surface
                : colors.onPrimary,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, at - Offset(text.width / 2, text.height / 2));
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      old.objects != objects ||
      old.view != view ||
      old.colors != colors ||
      !_sameSet(old.picked, picked);

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);
}

/// Opens Skip Objects; for the print page.
void openSkipObjects(BuildContext context, String printerId) => unawaited(
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PanelSkipObjectsPage(printerId: printerId),
    ),
  ),
);
