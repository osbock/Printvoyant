import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/drivers/camera/mjpeg_parser.dart';

Uint8List _jpeg(int id, {int size = 50}) => Uint8List.fromList([
      0xFF, 0xD8, 0xFF, 0xE0, // SOI + APP0
      for (var i = 0; i < size; i++) (id + i) % 200, // body without 0xFF
      0xFF, 0xD9, // EOI
    ]);

List<int> _part(Uint8List jpeg, {bool withLength = true}) => [
      ...ascii.encode('--frame\r\nContent-Type: image/jpeg\r\n'),
      if (withLength) ...ascii.encode('Content-Length: ${jpeg.length}\r\n'),
      ...ascii.encode('\r\n'),
      ...jpeg,
      ...ascii.encode('\r\n'),
    ];

void main() {
  test('frames with Content-Length, split at every byte', () {
    final a = _jpeg(1), b = _jpeg(2, size: 300);
    final stream = [..._part(a), ..._part(b)];
    final p = MjpegFrameParser();
    final frames = <Uint8List>[];
    for (final byte in stream) {
      frames.addAll(p.add([byte]));
    }
    expect(frames, [a, b]);
  });

  test('frames without Content-Length use JPEG markers', () {
    final a = _jpeg(3), b = _jpeg(4);
    final p = MjpegFrameParser();
    final frames = [
      ...p.add(_part(a, withLength: false).sublist(0, 30)),
      ...p.add([..._part(a, withLength: false).sublist(30), ..._part(b, withLength: false)]),
    ];
    expect(frames, [a, b]);
  });

  test('a frame containing 0xFFD9 inside is kept whole when Content-Length is given', () {
    final tricky = Uint8List.fromList([0xFF, 0xD8, 1, 2, 0xFF, 0xD9, 3, 4, 0xFF, 0xD9]);
    final frames = MjpegFrameParser().add(_part(tricky));
    expect(frames.single, tricky);

    // Same, fed one byte at a time, so the header arrives before the JPEG.
    final p = MjpegFrameParser();
    final split = <Uint8List>[];
    for (final byte in _part(tricky)) {
      split.addAll(p.add([byte]));
    }
    expect(split.single, tricky);
  });
}
