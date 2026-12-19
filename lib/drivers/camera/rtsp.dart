import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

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
  // Debug builds log everything; release builds only libmpv's errors, so a
  // camera that fails on someone's device leaves a trace in its log.
  // libmpv logs the play URL, login included: never let that through.
  player.stream.log.listen((l) => debugPrint('mpv ${l.level} [${l.prefix}] ${redactLogin(l.text.trim())}'));
  final native = player.platform;
  if (native is NativePlayer) {
    await native.setProperty('demuxer-lavf-o', 'rtsp_transport=tcp');
    await native.setProperty('cache', 'no');
    await native.setProperty('profile', 'low-latency');
    await native.setProperty('network-timeout', '10');
    await native.setProperty('aid', 'no');
  }
  _openPlayers.add(player);
  return player;
}

/// Players from [openRtspPlayer] that are not closed yet.
final _openPlayers = <Player>{};

/// Closes a player from [openRtspPlayer]; closing it again does nothing.
Future<void> closeRtspPlayer(Player p) async {
  if (_openPlayers.remove(p)) await p.dispose();
}

/// Closes every open player, for quitting the app. libmpv's thread calls
/// back into Dart while a player is open, and if the app exits under it the
/// process crashes on the way out (seen on macOS when closing the window).
Future<void> closeAllRtspPlayers({Duration timeout = const Duration(seconds: 2)}) async {
  final open = _openPlayers.toList();
  _openPlayers.clear();
  await Future.wait(open.map((p) => p.dispose())).timeout(timeout, onTimeout: () => const []);
}

/// The current video frame as JPEG, or null before there is one.
///
/// media_kit's own screenshot reads libmpv's byte array with a 64-bit
/// layout, which garbles the length on 32-bit ARM (many Android TVs) and
/// throws RangeError. There, libmpv writes the JPEG to a file instead.
Future<Uint8List?> rtspScreenshot(Player p) async {
  final native = p.platform;
  if (native is! NativePlayer || !_is32Bit) return p.screenshot(format: 'image/jpeg');
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/rtsp-${identityHashCode(p)}.jpg');
  try {
    await native.command(['screenshot-to-file', file.path, 'video']);
    if (!await file.exists()) return null;
    return await file.readAsBytes();
  } catch (_) {
    return null; // no frame yet
  } finally {
    if (await file.exists()) await file.delete();
  }
}

final bool _is32Bit = const {Abi.androidArm, Abi.androidIA32, Abi.linuxArm, Abi.linuxIA32}
    .contains(Abi.current());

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
      throw await rtspFailure(c, lastError);
    }
    while (DateTime.now().isBefore(deadline)) {
      final jpeg = await rtspScreenshot(player);
      if (jpeg != null && jpeg.isNotEmpty) return jpeg;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    throw const RtspError('No picture from camera');
  } finally {
    await closeRtspPlayer(player);
  }
}

/// libmpv reports a refused RTSP login as "Failed to recognize file format",
/// which says nothing useful. After such a failure, ask the camera directly
/// (DESCRIBE without a login) to tell a missing or wrong login apart from a
/// real format problem. Returns a better message, or null to keep libmpv's.
Future<String?> explainRtspFailure(CameraConfig c) async {
  final url = c.url;
  // RTSPS needs TLS, and Bambu cameras have their own login hints.
  if (url.scheme != 'rtsp') return null;
  try {
    final s = await Socket.connect(
      url.host,
      url.hasPort ? url.port : 554,
      timeout: const Duration(seconds: 5),
    );
    try {
      final plain = url.replace(userInfo: '');
      s.write(
        'DESCRIBE $plain RTSP/1.0\r\nCSeq: 1\r\nAccept: application/sdp\r\n\r\n',
      );
      await s.flush();
      final first = await s
          .cast<List<int>>()
          .transform(const SystemEncoding().decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 5));
      if (!first.contains(' 401')) return null;
      final hasUser = (c.secrets['user'] ?? '').isNotEmpty;
      return hasUser ? 'Camera login refused' : 'Camera wants a user and password';
    } finally {
      s.destroy();
    }
  } catch (_) {
    return null;
  }
}

/// The error to show when an RTSP camera gives no picture.
Future<Exception> rtspFailure(CameraConfig c, String? mpvError) async {
  if (mpvError == null) return TimeoutException('No picture');
  if (mpvError.toLowerCase().contains('recognize')) {
    final better = await explainRtspFailure(c);
    if (better != null) return RtspError(better);
  }
  return RtspError(redactLogin(mpvError));
}

class RtspError implements Exception {
  const RtspError(this.message);
  final String message;
  @override
  String toString() => message;
}
