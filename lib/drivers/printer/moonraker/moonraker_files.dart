import '../../../core/colors.dart';
import '../../../core/print_files.dart';

/// `server/files/directory?path=gcodes/<folder>&extended=true` result →
/// folders (by name), then files (newest first). Extended listings carry
/// each file's slicer metadata, so one request gives the whole screen.
List<PrintFile> filesFromDirectory(
  Map<String, Object?> result,
  String folder,
  Uri apiBase,
) {
  String pathOf(String name) => folder.isEmpty ? name : '$folder/$name';
  final dirs = <PrintFile>[
    for (final d in (result['dirs'] as List? ?? const []).whereType<Map>())
      if (d['dirname'] is String && !(d['dirname'] as String).startsWith('.'))
        PrintFile(
          path: pathOf(d['dirname'] as String),
          name: d['dirname'] as String,
          isFolder: true,
          modified: _time(d['modified']),
        ),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final files =
      <PrintFile>[
        for (final f in (result['files'] as List? ?? const []).whereType<Map>())
          if (f['filename'] is String)
            _file(
              f.cast<String, Object?>(),
              pathOf(f['filename'] as String),
              apiBase,
            ),
      ]..sort(
        (a, b) =>
            (b.modified ?? DateTime(0)).compareTo(a.modified ?? DateTime(0)),
      );
  return [...dirs, ...files];
}

PrintFile _file(Map<String, Object?> f, String path, Uri apiBase) {
  final est = _num(f['estimated_time']);
  return PrintFile(
    path: path,
    name: f['filename'] as String,
    size: _num(f['size'])?.toInt(),
    modified: _time(f['modified']),
    estimate: est == null || est <= 0 ? null : Duration(seconds: est.round()),
    grams: _num(f['filament_weight_total']),
    layers: _num(f['layer_count'])?.toInt(),
    height: _num(f['object_height']),
    filaments: _filaments(f),
    thumbnailUrl: _thumb(f, path, apiBase, small: true),
    previewUrl: _thumb(f, path, apiBase, small: false),
  );
}

/// One entry per tool with filament used. OrcaSlicer lists every filament
/// of the project, used or not; the per-tool weight tells which are used.
List<FileFilament> _filaments(Map<String, Object?> f) {
  final weights = (f['filament_weight'] ?? f['filament_weights']) is List
      ? [
          for (final w
              in (f['filament_weight'] ?? f['filament_weights']) as List)
            _num(w),
        ]
      : const <double?>[];
  final colours = f['filament_colour'] is String
      ? (f['filament_colour'] as String).split(';')
      : f['filament_colors'] is List
      ? [for (final c in f['filament_colors'] as List) '$c']
      : const <String>[];
  final types = f['filament_type'] is String
      ? (f['filament_type'] as String).split(';')
      : const <String>[];
  final n = [
    weights.length,
    colours.length,
    types.length,
  ].reduce((a, b) => a > b ? a : b);
  return [
    for (var i = 0; i < n; i++)
      if (weights.isEmpty || (i < weights.length && (weights[i] ?? 0) > 0))
        FileFilament(
          tool: i,
          type: i < types.length && types[i].trim().isNotEmpty
              ? types[i].trim()
              : null,
          colorArgb: i < colours.length ? rgbaToArgb(colours[i].trim()) : null,
          grams: i < weights.length ? weights[i] : null,
        ),
  ];
}

/// Thumbnail paths are relative to the file's folder.
Uri? _thumb(
  Map<String, Object?> f,
  String path,
  Uri apiBase, {
  required bool small,
}) {
  final thumbs = (f['thumbnails'] as List? ?? const [])
      .whereType<Map>()
      .toList();
  if (thumbs.isEmpty) return null;
  double w(Map t) => _num(t['width']) ?? 0;
  thumbs.sort((a, b) => w(a).compareTo(w(b)));
  // Lists want something around 96 px; the file screen the largest.
  final pick = small
      ? thumbs.firstWhere((t) => w(t) >= 96, orElse: () => thumbs.last)
      : thumbs.last;
  final rel = pick['relative_path'];
  if (rel is! String) return null;
  final dir = path.contains('/')
      ? path.substring(0, path.lastIndexOf('/') + 1)
      : '';
  final segs = ['server', 'files', 'gcodes', ...'$dir$rel'.split('/')];
  return apiBase.replace(pathSegments: segs.where((s) => s.isNotEmpty));
}

DateTime? _time(Object? v) {
  final s = _num(v);
  return s == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch((s * 1000).round());
}

double? _num(Object? v) =>
    v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);

/// `server.files.start_local_print` parameters, as the Snapmaker U1's screen
/// sends them: `map_table` pairs each of the 32 filament numbers with the
/// toolhead that prints it, unused ones with the first.
Map<String, Object?> startLocalPrintParams(
  String path,
  StartOptions options, {
  int tools = 4,
}) => {
  'type': 'gcode',
  'path': path,
  'print_plate': 0,
  'options': {
    'map_table': [
      for (var i = 0; i < 32; i++)
        [i, options.toolMap[i] ?? (i < tools ? i : 0)],
    ],
    'bed_level': options.bedLeveling ? 1 : 0,
    'time_lapse_camera': options.timelapse ? 1 : 0,
    // Dynamic Flow Calibration: off; what the screen sends when it is on
    // isn't known yet.
    'flow_calibrate': 0,
    'flow_calibrate_extruders': <int>[],
    'end_unload_filament': [for (var i = 0; i < tools; i++) 0],
  },
};
