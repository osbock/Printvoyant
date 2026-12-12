// Camera pictures for the photo gallery.

import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'models.dart';

/// The gallery album pictures go into (Android; iOS saves to the library).
const captureAlbum = 'Printvoyant';

bool _isJpeg(Uint8List b) => b.length > 3 && b[0] == 0xFF && b[1] == 0xD8;

/// [picture] (JPEG, or PNG from WebRTC) as a JPEG turned the way the
/// camera view shows it: flipped, then rotated clockwise by
/// [CameraConfig.rotation]. A JPEG that needs no turning is kept as it
/// came from the camera. Slow for big pictures: run it with `compute`.
Uint8List orientedJpeg((Uint8List, CameraConfig) args) {
  final (picture, cam) = args;
  final turns = (cam.rotation ~/ 90) % 4;
  if (_isJpeg(picture) && !cam.flipHorizontal && !cam.flipVertical && turns == 0) return picture;
  var image = img.decodeImage(picture);
  if (image == null) throw const FormatException('The camera picture could not be read');
  if (cam.flipHorizontal && cam.flipVertical) {
    image = img.flip(image, direction: img.FlipDirection.both);
  } else if (cam.flipHorizontal) {
    image = img.flipHorizontal(image);
  } else if (cam.flipVertical) {
    image = img.flipVertical(image);
  }
  if (turns != 0) image = img.copyRotate(image, angle: turns * 90);
  return img.encodeJpg(image, quality: 92);
}

/// The picture's file name without extension, e.g.
/// "x-wing 2026-12-11 19-42-05". Characters galleries dislike become "-".
String captureName(String label, DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  final safe = label.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '-').trim();
  final stamp = '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}-${two(t.minute)}-${two(t.second)}';
  return safe.isEmpty ? stamp : '$safe $stamp';
}
