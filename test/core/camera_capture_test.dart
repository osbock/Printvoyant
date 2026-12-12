import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:printvoyant/core/camera_capture.dart';
import 'package:printvoyant/core/models.dart';

CameraConfig _cam({int rotation = 0, bool flipH = false, bool flipV = false}) => CameraConfig(
      id: 'c',
      name: 'Cam',
      kind: CameraKind.mjpeg,
      url: Uri.parse('http://10.0.0.5/stream'),
      rotation: rotation,
      flipHorizontal: flipH,
      flipVertical: flipV,
    );

/// 4 × 2 picture: left half red, right half blue.
Uint8List _picture({bool png = false}) {
  final im = img.Image(width: 4, height: 2);
  for (var y = 0; y < 2; y++) {
    for (var x = 0; x < 4; x++) {
      im.setPixelRgb(x, y, x < 2 ? 255 : 0, 0, x < 2 ? 0 : 255);
    }
  }
  return png ? img.encodePng(im) : img.encodeJpg(im, quality: 100);
}

bool _reddish(img.Pixel p) => p.r > 128 && p.b < 128;

void main() {
  test('a JPEG that needs no turning is kept byte for byte', () {
    final jpeg = _picture();
    expect(identical(orientedJpeg((jpeg, _cam())), jpeg), isTrue);
  });

  test('PNG (WebRTC) becomes JPEG', () {
    final out = orientedJpeg((_picture(png: true), _cam()));
    expect(out.sublist(0, 2), [0xFF, 0xD8]);
  });

  test('rotation 90 turns clockwise, as the view does', () {
    final out = img.decodeJpg(orientedJpeg((_picture(), _cam(rotation: 90))))!;
    expect((out.width, out.height), (2, 4));
    // Red was on the left; clockwise puts it on top.
    expect(_reddish(out.getPixel(0, 0)), isTrue);
    expect(_reddish(out.getPixel(1, 3)), isFalse);
  });

  test('horizontal flip swaps left and right', () {
    final out = img.decodeJpg(orientedJpeg((_picture(), _cam(flipH: true))))!;
    expect(_reddish(out.getPixel(3, 0)), isTrue);
    expect(_reddish(out.getPixel(0, 0)), isFalse);
  });

  test('file names', () {
    final t = DateTime(2026, 12, 11, 9, 4, 5);
    expect(captureName('x-wing', t), 'x-wing 2026-12-11 09-04-05');
    expect(captureName('a/b: c', t), 'a-b- c 2026-12-11 09-04-05');
    expect(captureName('', t), '2026-12-11 09-04-05');
  });
}
