import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// What the front of a Bambu Studio / OrcaSlicer `.gcode.3mf` tells us
/// (spec §6.3). The slicer writes the plate images, `plate_N.json` and
/// `project_settings.config` before the G-code, whose header has the time
/// and weight, so the first tens of KB are enough. Entries use data
/// descriptors (sizes after the data), so the zip is walked by finding
/// each descriptor rather than trusting the local headers.
class Bambu3mfFront {
  Uint8List? image;

  /// Project filament indexes the plate uses (0-based), with their colours.
  List<int> filamentIds = const [];
  List<String> filamentColors = const [];

  /// Filament type per project filament.
  List<String> filamentTypes = const [];
  Duration? estimate;
  double? grams;
  int? layers;
  double? height;

  /// The G-code header was read: nothing more to learn from the file.
  bool headerRead = false;
}

const _maxFront = 1024 * 1024;

/// For BambuFtps.read: stop once the G-code header was read (or the front
/// is implausibly large).
bool enoughOf3mf(Uint8List soFar, {int plate = 1}) =>
    soFar.length >= _maxFront || parse3mfFront(soFar, plate: plate).headerRead;

Bambu3mfFront parse3mfFront(Uint8List b, {int plate = 1}) {
  final out = Bambu3mfFront();
  final bd = ByteData.sublistView(b);
  var i = 0;
  while (i + 30 <= b.length && bd.getUint32(i, Endian.little) == 0x04034b50) {
    final flag = bd.getUint16(i + 6, Endian.little);
    final method = bd.getUint16(i + 8, Endian.little);
    var csize = bd.getUint32(i + 18, Endian.little);
    final nameLen = bd.getUint16(i + 26, Endian.little);
    final extraLen = bd.getUint16(i + 28, Endian.little);
    final start = i + 30 + nameLen + extraLen;
    if (start > b.length) break;
    final name = utf8.decode(b.sublist(i + 30, i + 30 + nameLen), allowMalformed: true);
    int? next;
    if (flag & 8 != 0) {
      final d = _findDescriptor(b, bd, start);
      if (d != null) {
        csize = d.$1;
        next = d.$2;
      }
    } else if (start + csize <= b.length) {
      next = start + csize;
    }
    final end = next == null ? b.length : start + csize;
    final complete = next != null;
    if (name == 'Metadata/plate_$plate.gcode') {
      // Often cut short: inflate what there is and read the header.
      _readHeader(utf8.decode(_inflate(b, start, end, method, limit: 16 * 1024), allowMalformed: true), out);
      break;
    }
    if (!complete) break;
    Uint8List data() => _inflate(b, start, end, method);
    switch (name) {
      case final n when n == 'Metadata/plate_$plate.png':
        out.image = data();
      case final n when n == 'Metadata/plate_$plate.json':
        _readPlateJson(data(), out);
      case 'Metadata/project_settings.config':
        _readProjectSettings(data(), out);
    }
    i = next;
  }
  return out;
}

/// The data descriptor after an entry: `PK 07 08`, CRC, compressed size,
/// size. A match only counts if its compressed size equals the distance
/// from the data start, so bytes inside compressed data can't fool it.
(int, int)? _findDescriptor(Uint8List b, ByteData bd, int start) {
  for (var p = start; p + 16 <= b.length; p++) {
    if (b[p] == 0x50 && b[p + 1] == 0x4b && b[p + 2] == 0x07 && b[p + 3] == 0x08) {
      if (bd.getUint32(p + 8, Endian.little) == p - start) return (p - start, p + 16);
    }
  }
  return null;
}

Uint8List _inflate(Uint8List b, int start, int end, int method, {int? limit}) {
  final data = Uint8List.sublistView(b, start, end);
  if (method == 0) return limit == null || data.length <= limit ? data : data.sublist(0, limit);
  final filter = RawZLibFilter.inflateFilter(raw: true);
  final out = BytesBuilder(copy: false);
  try {
    filter.process(data, 0, data.length);
    while (limit == null || out.length < limit) {
      final chunk = filter.processed(flush: false);
      if (chunk == null) break;
      out.add(chunk);
    }
  } catch (_) {
    // Truncated or odd data: keep what was inflated.
  }
  return out.takeBytes();
}

void _readPlateJson(Uint8List data, Bambu3mfFront out) {
  try {
    final j = jsonDecode(utf8.decode(data)) as Map;
    out.filamentIds = [for (final v in (j['filament_ids'] as List? ?? const [])) (v as num).toInt()];
    out.filamentColors = [for (final v in (j['filament_colors'] as List? ?? const [])) '$v'];
  } catch (_) {}
}

void _readProjectSettings(Uint8List data, Bambu3mfFront out) {
  try {
    final j = jsonDecode(utf8.decode(data)) as Map;
    final t = j['filament_type'];
    if (t is List) out.filamentTypes = [for (final v in t) '$v'];
  } catch (_) {}
}

/// The header of a plain `.gcode` file from Bambu Studio / OrcaSlicer.
Bambu3mfFront parseGcodeHeader(Uint8List front) {
  final out = Bambu3mfFront();
  _readHeader(utf8.decode(front, allowMalformed: true), out);
  return out;
}

/// For BambuFtps.read on a plain `.gcode`.
bool enoughOfGcode(Uint8List soFar) =>
    soFar.length >= 64 * 1024 || parseGcodeHeader(soFar).headerRead;

void _readHeader(String text, Bambu3mfFront out) {
  for (final line in const LineSplitter().convert(text)) {
    if (line.startsWith('; HEADER_BLOCK_END')) {
      out.headerRead = true;
      break;
    }
    final est = RegExp(r'total estimated time:\s*(.+)$').firstMatch(line);
    if (est != null) out.estimate = parseBambuDuration(est[1]!);
    final g = RegExp(r'total filament weight \[g\]\s*:\s*([\d.]+)').firstMatch(line);
    if (g != null) out.grams = double.tryParse(g[1]!);
    final l = RegExp(r'total layer number:\s*(\d+)').firstMatch(line);
    if (l != null) out.layers = int.tryParse(l[1]!);
    final z = RegExp(r'max_z_height:\s*([\d.]+)').firstMatch(line);
    if (z != null) out.height = double.tryParse(z[1]!);
  }
}

/// `1d 2h 4m 49s` (any of the parts) → Duration; null if none.
Duration? parseBambuDuration(String s) {
  int part(String u) => int.tryParse(RegExp('(\\d+)$u').firstMatch(s)?.group(1) ?? '') ?? 0;
  final d = Duration(days: part('d'), hours: part('h'), minutes: part('m'), seconds: part('s'));
  return d == Duration.zero ? null : d;
}
