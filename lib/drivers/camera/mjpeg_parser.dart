import 'dart:typed_data';

/// Splits an MJPEG byte stream (multipart/x-mixed-replace) into JPEG frames.
///
/// Uses each part's Content-Length when the server sends one (camera-streamer
/// and mjpg-streamer do) and falls back to the JPEG start/end markers.
class MjpegFrameParser {
  MjpegFrameParser({this.maxBuffer = 8 * 1024 * 1024});

  final int maxBuffer;
  Uint8List _data = Uint8List(256 * 1024);
  int _len = 0;

  static final _contentLength = RegExp(r'content-length:\s*(\d+)', caseSensitive: false);

  /// Feeds a chunk; returns the complete frames it finished.
  List<Uint8List> add(List<int> chunk) {
    _append(chunk);
    final frames = <Uint8List>[];
    while (true) {
      final f = _next();
      if (f == null) break;
      frames.add(f);
    }
    if (_len > maxBuffer) _len = 0; // garbage stream; start over
    return frames;
  }

  void _append(List<int> chunk) {
    if (_len + chunk.length > _data.length) {
      var size = _data.length * 2;
      while (size < _len + chunk.length) {
        size *= 2;
      }
      _data = Uint8List(size)..setRange(0, _len, _data);
    }
    _data.setRange(_len, _len + chunk.length, chunk);
    _len += chunk.length;
  }

  Uint8List? _next() {
    final soi = _find(0xD8, 0);
    if (soi < 0) {
      // Part headers are small: keep them until the JPEG starts (they hold
      // Content-Length). Drop junk only if it grows large.
      if (_len > 4096) _consume(_len - 1);
      return null;
    }
    final header = String.fromCharCodes(_data, 0, soi);
    final m = _contentLength.allMatches(header).lastOrNull;
    if (m != null) {
      final n = int.parse(m.group(1)!);
      if (soi + n > _len) return null; // wait for the rest
      final frame = Uint8List.fromList(Uint8List.sublistView(_data, soi, soi + n));
      _consume(soi + n);
      return frame;
    }
    final eoi = _find(0xD9, soi + 2);
    if (eoi < 0) return null;
    final frame = Uint8List.fromList(Uint8List.sublistView(_data, soi, eoi + 2));
    _consume(eoi + 2);
    return frame;
  }

  /// Index of the 0xFF before [marker], searching from [from].
  int _find(int marker, int from) {
    for (var i = from; i < _len - 1; i++) {
      if (_data[i] == 0xFF && _data[i + 1] == marker) return i;
    }
    return -1;
  }

  void _consume(int n) {
    _data.setRange(0, _len - n, _data, n);
    _len -= n;
  }
}
