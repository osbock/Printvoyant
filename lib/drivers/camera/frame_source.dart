import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/models.dart';
import '../../core/tls_pin.dart';
import 'mjpeg_parser.dart';

/// Opens a camera as a stream of JPEG frames. Cancelling the subscription
/// closes the connection (that is what "pause" does).
Stream<Uint8List> openFrames(CameraConfig camera) => switch (camera.kind) {
      CameraKind.mjpeg => _mjpeg(camera.url),
      CameraKind.bambuJpeg => bambuFrames(camera),
      CameraKind.snapshot => throw ArgumentError('snapshot cameras are polled'),
      CameraKind.rtsp => throw ArgumentError('RTSP cameras play through media_kit'),
      CameraKind.crealityWebrtc => throw ArgumentError('Creality cameras play through WebRTC'),
    };

class CameraHttpError implements Exception {
  const CameraHttpError(this.message, {this.detail});
  final String message;

  /// The whole story, for the error's details dialog (and a bug report).
  final String? detail;
  @override
  String toString() => message;
}

Stream<Uint8List> _mjpeg(Uri url) {
  final client = http.Client();
  late final StreamController<Uint8List> out;
  StreamSubscription<List<int>>? sub;
  out = StreamController<Uint8List>(
    onListen: () async {
      try {
        final resp = await client.send(http.Request('GET', url)).timeout(const Duration(seconds: 8));
        if (resp.statusCode != 200) throw CameraHttpError('HTTP ${resp.statusCode}');
        final parser = MjpegFrameParser();
        sub = resp.stream.listen(
          (chunk) {
            for (final f in parser.add(chunk)) {
              out.add(f);
            }
          },
          onError: out.addError,
          onDone: out.close,
        );
      } catch (e) {
        out.addError(e);
        await out.close();
      }
    },
    onCancel: () async {
      await sub?.cancel();
      client.close();
    },
  );
  return out.stream;
}

/// Bambu A1/P1 camera (verified on an A1 mini, docs/spikes/m0-bambu-a1-mini.md):
/// TLS to port 6000, an 80-byte login, then frames of a 16-byte header
/// (payload length in the first 3 bytes, little-endian) and one JPEG.
Stream<Uint8List> bambuFrames(CameraConfig camera) {
  late final StreamController<Uint8List> out;
  SecureSocket? socket;
  StreamSubscription<Uint8List>? sub;
  out = StreamController<Uint8List>(
    onListen: () async {
      try {
        final host = camera.url.host;
        final port = camera.url.hasPort ? camera.url.port : 6000;
        socket = await SecureSocket.connect(host, port,
            timeout: const Duration(seconds: 8),
            onBadCertificate: pinChecker(camera.pinSha256, (_) {}));
        socket!.add(bambuCameraLogin(
            camera.secrets['user'] ?? 'bblp', camera.secrets['accessCode'] ?? ''));
        final reader = BambuFrameReader();
        sub = socket!.listen(
          (chunk) {
            for (final f in reader.add(chunk)) {
              out.add(f);
            }
          },
          onError: out.addError,
          onDone: () {
            if (!out.isClosed) {
              out.addError(const CameraHttpError('Camera closed the connection (check the access code)'));
              out.close();
            }
          },
        );
      } on HandshakeException {
        out.addError(const CertificateChanged());
        await out.close();
      } catch (e) {
        out.addError(e);
        await out.close();
      }
    },
    onCancel: () async {
      await sub?.cancel();
      socket?.destroy();
    },
  );
  return out.stream;
}

Uint8List bambuCameraLogin(String user, String accessCode) {
  final b = BytesBuilder();
  final head = ByteData(16)
    ..setUint32(0, 0x40, Endian.little)
    ..setUint32(4, 0x3000, Endian.little);
  b.add(head.buffer.asUint8List());
  for (final s in [user, accessCode]) {
    final bytes = Uint8List(32)..setRange(0, s.length.clamp(0, 32), s.codeUnits);
    b.add(bytes);
  }
  return b.toBytes();
}

/// Splits the port-6000 byte stream into JPEG frames.
class BambuFrameReader {
  final _buf = BytesBuilder(copy: false);
  Uint8List _pending = Uint8List(0);

  List<Uint8List> add(List<int> chunk) {
    _buf.add(_pending);
    _buf.add(chunk);
    var data = _buf.takeBytes();
    final frames = <Uint8List>[];
    while (data.length >= 16) {
      final n = data[0] | (data[1] << 8) | (data[2] << 16);
      if (n <= 0 || n > 5 * 1024 * 1024) {
        data = Uint8List(0); // out of sync: drop and wait for the next frame
        break;
      }
      if (data.length < 16 + n) break;
      frames.add(Uint8List.fromList(Uint8List.sublistView(data, 16, 16 + n)));
      data = Uint8List.sublistView(data, 16 + n);
    }
    _pending = Uint8List.fromList(data);
    return frames;
  }
}
