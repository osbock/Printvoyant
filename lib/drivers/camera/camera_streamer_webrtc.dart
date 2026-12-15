import 'dart:async';
import 'dart:convert';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;

/// A WebRTC camera connection, whatever its signalling.
abstract interface class WebRtcCamera {
  /// Opens the connection; completes with the video stream once video flows.
  Future<MediaStream> connect({Duration timeout});

  /// Completes with an error when the connection fails or drops.
  Future<Object> get failed;

  /// Bytes received so far on the video stream, for the data-use label.
  Future<int?> bytesReceived();

  Future<void> close();
}

/// WebRTC from camera-streamer (Klipper printers such as the Snapmaker U1).
///
/// camera-streamer has its own signalling, not WHEP (spikes/m0-u1-moonraker.md):
/// JSON POSTs to the `/webcam/webrtc` URL:
/// 1. `{"type":"request"}` → the server's SDP offer and a session `id`;
/// 2. `{"type":"answer","id":…,"sdp":…}` with our answer;
/// 3. `{"type":"remote_candidate","id":…,"candidates":[…]}` for our ICE candidates.
/// The server may open a `keepalive` data channel that expects "pong" replies.
///
/// No STUN server: the phone reaches the printer on the LAN or over a VPN,
/// so host candidates are enough and nothing goes to an outside server.
class CameraStreamerWebRtc implements WebRtcCamera {
  CameraStreamerWebRtc(this.url, {Map<String, String> headers = const {}})
    : _headers = {'Content-Type': 'application/json', ...headers};

  final Uri url;
  final Map<String, String> _headers;
  final _http = http.Client();
  RTCPeerConnection? _pc;
  String? _id;
  bool _closed = false;

  final _stream = Completer<MediaStream>();
  final _connected = Completer<void>();
  final _failed = Completer<Object>();

  /// Completes with an error message when the connection fails or drops
  /// after it was up.
  @override
  Future<Object> get failed => _failed.future;

  /// Opens the connection; completes with the video stream once a track arrives.
  @override
  Future<MediaStream> connect({
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final offer = await _post({
      'type': 'request',
      'iceServers': const [],
      'keepAlive': true,
    });
    if (_closed) throw StateError('closed');
    _id = offer['id'] as String?;
    final pc = _pc = await createPeerConnection({
      'sdpSemantics': 'unified-plan',
      'iceServers': const [],
    });
    pc.onConnectionState = (s) {
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected &&
          !_connected.isCompleted) {
        _connected.complete();
      }
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
          s == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _fail(
          'WebRTC connection ${s.name.replaceFirst('RTCPeerConnectionState', '').toLowerCase()}',
        );
      }
    };
    pc.onDataChannel = (channel) {
      if (channel.label == 'keepalive') {
        channel.onMessage = (_) => channel.send(RTCDataChannelMessage('pong'));
      }
    };
    pc.onTrack = (event) {
      if (event.track.kind == 'video' &&
          event.streams.isNotEmpty &&
          !_stream.isCompleted) {
        _stream.complete(event.streams.first);
      }
    };
    pc.onIceCandidate = (c) {
      if (c.candidate == null || c.candidate!.isEmpty || _closed) return;
      _post({
        'type': 'remote_candidate',
        'id': _id,
        'candidates': [c.toMap()],
      }).ignore();
    };
    await pc.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );
    await pc.setRemoteDescription(
      RTCSessionDescription(offer['sdp'] as String?, offer['type'] as String?),
    );
    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);
    await _post({'type': answer.type, 'id': _id, 'sdp': answer.sdp});
    return Future.any([
      _flowing(),
      _failed.future.then<MediaStream>((e) => throw e),
    ]).timeout(timeout);
  }

  /// The track is announced as soon as the offer is read, before any video
  /// can arrive. Only count the stream as working once the connection is up
  /// and video bytes come in: over a VPN the connection may never form, and
  /// the caller then falls back to MJPEG on the timeout.
  Future<MediaStream> _flowing() async {
    final stream = await _stream.future;
    await _connected.future;
    while (!_closed) {
      final b = await bytesReceived();
      if (b != null && b > 0) return stream;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw StateError('closed');
  }

  /// Bytes received so far on the video stream, for the data-use label.
  @override
  Future<int?> bytesReceived() async {
    final pc = _pc;
    if (pc == null) return null;
    for (final r in await pc.getStats()) {
      if (r.type == 'inbound-rtp' && r.values['kind'] == 'video') {
        final b = r.values['bytesReceived'];
        if (b is num) return b.toInt();
      }
    }
    return null;
  }

  void _fail(Object e) {
    if (!_failed.isCompleted && !_closed) _failed.complete(e);
  }

  Future<Map<String, Object?>> _post(Map<String, Object?> body) async {
    final r = await _http
        .post(url, headers: _headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) {
      throw StateError('WebRTC signalling: HTTP ${r.statusCode}');
    }
    if (r.body.trim().isEmpty) return const {};
    final j = jsonDecode(r.body);
    return j is Map ? j.cast<String, Object?>() : const {};
  }

  @override
  Future<void> close() async {
    _closed = true;
    _http.close();
    final pc = _pc;
    _pc = null;
    await pc?.close();
  }
}
