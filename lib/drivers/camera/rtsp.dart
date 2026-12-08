import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/models.dart';
import '../../core/tls_pin.dart';

/// RTSP and RTSPS cameras (Bambu X1/H2 on port 322, IP cameras), played by
/// libmpv through media_kit.
///
/// The login comes from the camera's secrets (`user`, and `password` or the
/// Bambu `accessCode`) and is only put into the URL handed to the player,
/// never stored in it.
Uri rtspPlayUrl(CameraConfig c) {
  final user = c.secrets['user'] ?? '';
  final pass = c.secrets['password'] ?? c.secrets['accessCode'] ?? '';
  if (user.isEmpty) return c.url;
  final info = pass.isEmpty
      ? Uri.encodeComponent(user)
      : '${Uri.encodeComponent(user)}:${Uri.encodeComponent(pass)}';
  return c.url.replace(userInfo: info);
}

/// `rtsps://user:pass@host/...` → `rtsps://***@host/...`, for logs and errors.
String redactLogin(String s) =>
    s.replaceAllMapped(RegExp(r'(\w+://)[^/@\s]+@'), (m) => '${m[1]}***@');

/// libmpv can't check a pinned self-signed certificate, so for RTSPS with a
/// pin (Bambu) the app checks the certificate itself before playing.
Future<void> checkRtspsPin(CameraConfig c) async {
  final pin = c.pinSha256;
  if (c.url.scheme != 'rtsps' || pin == null || pin.isEmpty) return;
  var bad = false;
  try {
    final s = await SecureSocket.connect(
      c.url.host,
      c.url.hasPort ? c.url.port : 322,
      timeout: const Duration(seconds: 8),
      onBadCertificate: (cert) => !(bad = certSha256(cert) != pin),
    );
    s.destroy();
  } on HandshakeException {
    if (bad) throw const CertificateChanged();
    rethrow;
  }
}

/// A player set up for live camera video: RTSP over TCP (works through
/// VPNs and NAT), no buffering beyond what decoding needs, no audio.
Future<Player> openRtspPlayer(CameraConfig c) async {
  await checkRtspsPin(c);
  final player = Player(
    configuration: PlayerConfiguration(
      muted: true,
      title: 'Printvoyant',
      logLevel: kDebugMode ? MPVLogLevel.v : MPVLogLevel.error,
    ),
  );
  if (kDebugMode) {
    // libmpv logs the play URL, login included: never let that through.
    player.stream.log.listen((l) => debugPrint('mpv ${l.level} [${l.prefix}] ${redactLogin(l.text.trim())}'));
  }
  final native = player.platform;
  if (native is NativePlayer) {
    await native.setProperty('demuxer-lavf-o', 'rtsp_transport=tcp');
    await native.setProperty('cache', 'no');
    await native.setProperty('profile', 'low-latency');
    await native.setProperty('network-timeout', '10');
    await native.setProperty('aid', 'no');
  }
  return player;
}

/// Estimated video bit rate in Mbit/s, from libmpv; null if unknown.
Future<double?> rtspMbps(Player p) async {
  final native = p.platform;
  if (native is! NativePlayer) return null;
  final v = double.tryParse(await native.getProperty('video-bitrate'));
  return v == null || v <= 0 ? null : v / 1e6;
}

/// One JPEG frame, for dashboard tiles of RTSP cameras without a snapshot
/// URL: connect, wait for the first decoded frame, grab it, disconnect.
Future<Uint8List> grabRtspFrame(CameraConfig c, {Duration timeout = const Duration(seconds: 15)}) async {
  final player = await openRtspPlayer(c);
  try {
    String? lastError; // may be recoverable (see CameraView)
    player.stream.error.listen((e) => lastError = e);
    // Without a VideoController media_kit disables the video track; decode
    // it anyway (to libmpv's null output) so there is a frame to grab.
    final native = player.platform;
    if (native is NativePlayer) {
      await native.setProperty('vid', 'auto');
      await native.setProperty('vo', 'null');
    }
    await player.open(Media(rtspPlayUrl(c).toString()));
    // No video widget here, so libmpv decodes to its null output; the
    // screenshot comes from the last decoded frame once there is one.
    final deadline = DateTime.now().add(timeout);
    try {
      await player.stream.width.firstWhere((w) => w != null && w > 0).timeout(timeout);
    } on TimeoutException {
      throw lastError == null ? TimeoutException('No picture') : RtspError(redactLogin(lastError!));
    }
    while (DateTime.now().isBefore(deadline)) {
      final jpeg = await player.screenshot(format: 'image/jpeg');
      if (jpeg != null && jpeg.isNotEmpty) return jpeg;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    throw const RtspError('No picture from camera');
  } finally {
    await player.dispose();
  }
}

class RtspError implements Exception {
  const RtspError(this.message);
  final String message;
  @override
  String toString() => message;
}
