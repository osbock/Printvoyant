import '../../../core/print_files.dart';

/// `GET /api/v1/files/<storage>/<folder>/` → folders (by name), then files
/// (newest first). Paths use the printer's short 8.3 names, which is what
/// the API takes; the user sees `display_name`.
///
/// The MK3.9S listing has no size, time or filament. PrusaSlicer's default
/// file name ends in `_<nozzle>n_<layer>mm_<material>_<printer>_<time>`, so
/// the estimate and material come from there when the name has them.
List<PrintFile> filesFromPrusaListing(
  Map<String, Object?> listing,
  String folder,
  Uri base,
) {
  String pathOf(String name) => folder.isEmpty ? name : '$folder/$name';
  final dirs = <PrintFile>[];
  final files = <PrintFile>[];
  for (final c in (listing['children'] as List? ?? const []).whereType<Map>()) {
    final name = c['name'];
    if (name is! String || name.isEmpty) continue;
    final shown = (c['display_name'] as String?)?.trim();
    final label = shown == null || shown.isEmpty ? name : shown;
    final ts = c['m_timestamp'];
    final modified = ts is num ? DateTime.fromMillisecondsSinceEpoch((ts * 1000).round()) : null;
    if (c['type'] == 'FOLDER') {
      dirs.add(PrintFile(path: pathOf(name), name: label, isFolder: true, modified: modified));
    } else if (c['type'] == 'PRINT_FILE') {
      final refs = c['refs'] is Map ? (c['refs'] as Map).cast<String, Object?>() : const <String, Object?>{};
      final thumb = refs['thumbnail'] is String ? base.replace(path: refs['thumbnail'] as String) : null;
      final fromName = parsePrusaSlicerName(label);
      files.add(PrintFile(
        path: pathOf(name),
        name: label,
        size: (c['size'] as num?)?.toInt(),
        modified: modified,
        estimate: fromName.estimate,
        filaments: fromName.material == null
            ? const []
            : [FileFilament(tool: 0, type: fromName.material)],
        thumbnailUrl: thumb,
        previewUrl: thumb,
      ));
    }
  }
  dirs.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  files.sort((a, b) => (b.modified ?? DateTime(0)).compareTo(a.modified ?? DateTime(0)));
  return [...dirs, ...files];
}

final _slicerName = RegExp(
  r'_[\d.]+n_[\d.]+mm_([A-Za-z][A-Za-z0-9+\-]*)_.+?_((?:\d+d)?(?:\d+h)?(?:\d+m)?(?:\d+s)?)\.b?gcode$',
  caseSensitive: false,
);

/// Estimate and material from a PrusaSlicer default name such as
/// `rings-test-6_0.4n_0.2mm_PLA_MK3.9S_1h17m.bgcode`; nulls otherwise.
({Duration? estimate, String? material}) parsePrusaSlicerName(String name) {
  final m = _slicerName.firstMatch(name);
  if (m == null) return (estimate: null, material: null);
  int part(String unit) =>
      int.tryParse(RegExp('(\\d+)$unit').firstMatch(m[2]!)?.group(1) ?? '') ?? 0;
  final d = Duration(days: part('d'), hours: part('h'), minutes: part('m'), seconds: part('s'));
  return (estimate: d == Duration.zero ? null : d, material: m[1]!.toUpperCase());
}
