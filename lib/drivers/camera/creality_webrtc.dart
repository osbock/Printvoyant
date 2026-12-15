import 'dart:async';
import 'dart:convert';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;

import 'camera_streamer_webrtc.dart';

/// WebRTC from Creality K2-series printers (K2, K2 Plus, K2 Pro), whose
/// camera has no MJPEG, snapshot or RTSP: only WebRTC on port 8000.
///
/// Signalling, as go2rtc does it (`internal/webrtc/client_creality.go`):
/// one POST to `http://<printer>:8000/call/webrtc_local` whose body is
/// base64(JSON `{"type":"offer","sdp":…}`), with all ICE candidates in the
/// offer (no trickle). The reply is base64(JSON) with the answer in `sdp`.
/// Video only, receive only. No login.
class CrealityWebRtc implements WebRtcCamera {
  CrealityWebRtc(this.url);

  final Uri url;
  final _http = http.Client();
  RTCPeerConnection? _pc;
  bool _closed = false;

  final _stream = Completer<MediaStream>();
  final _connected = Completer<void>();
  final _failed = Completer<Object>();

  @override
  Future<Object> get failed => _failed.future;

  @override
  Future<MediaStream> connect({
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final pc = _pc = await createPeerConnection({
      'sdpSemantics': 'unified-plan',
      'iceServers': const [],
    });
    final gathered = Completer<void>();
    pc.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !gathered.isCompleted) {
        gathered.complete();
      }
    };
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
    pc.onTrack = (event) {
      if (event.track.kind == 'video' &&
          event.streams.isNotEmpty &&
          !_stream.isCompleted) {
        _stream.complete(event.streams.first);
      }
    };
    await pc.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );
    await pc.setLocalDescription(await pc.createOffer());
    // The printer takes no trickled candidates: wait until they are all in
    // the offer. Host candidates on a LAN come in well under a second.
    await gathered.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    if (_closed) throw StateError('closed');
    final offer = (await pc.getLocalDescription())!;

    final r = await _http
        .post(
          url,
          // Sic: go2rtc sends this, and the printer is known to accept it.
          headers: const {'Content-Type': 'plain/text'},
          body: crealityEncode(offer.sdp!),
        )
        .timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) {
      throw StateError('WebRTC signalling: HTTP ${r.statusCode}');
    }
    final answer = crealityDecode(r.body);
    if (_closed) throw StateError('closed');
    try {
      await pc.setRemoteDescription(RTCSessionDescription(answer, 'answer'));
    } catch (_) {
      // go2rtc drops the answer's first video codec and an extra fmtp line
      // its WebRTC library can't parse; try that before giving up.
      await pc.setRemoteDescription(
        RTCSessionDescription(fixCrealitySdp(answer), 'answer'),
      );
    }
    return Future.any([
      _flowing(),
      _failed.future.then<MediaStream>((e) => throw e),
    ]).timeout(timeout);
  }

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

  @override
  Future<void> close() async {
    _closed = true;
    _http.close();
    final pc = _pc;
    _pc = null;
    await pc?.close();
  }
}

/// The request body: base64 of `{"type":"offer","sdp":…}`.
String crealityEncode(String offerSdp) =>
    base64.encode(utf8.encode(jsonEncode({'type': 'offer', 'sdp': offerSdp})));

/// The answer SDP from the printer's base64(JSON) reply.
String crealityDecode(String body) {
  final j = jsonDecode(utf8.decode(base64.decode(body.trim())));
  final sdp = j is Map ? j['sdp'] : null;
  if (sdp is! String || sdp.isEmpty) {
    throw const FormatException('No SDP answer from the camera');
  }
  return sdp;
}

/// go2rtc's `fixCrealitySDP`: in the first media section, drop the first
/// payload type with its rtpmap/fmtp lines, and any `x-google` fmtp line.
String fixCrealitySdp(String sdp) {
  final lines = sdp.split(RegExp(r'\r?\n'));
  final out = <String>[];
  var section = -1; // -1 session, 0 first media, 1+ later media
  String? skip;
  for (final line in lines) {
    if (line.startsWith('m=')) {
      section++;
      if (section == 0) {
        final parts = line.split(' ');
        // m=video <port> <proto> <pt> <pt>…
        if (parts.length > 4) {
          skip = parts[3];
          out.add([...parts.take(3), ...parts.skip(4)].join(' '));
          continue;
        }
      }
    }
    if (section == 0 && skip != null) {
      final rtp = line.startsWith('a=rtpmap:') || line.startsWith('a=fmtp:');
      if (rtp) {
        final value = line.substring(line.indexOf(':') + 1);
        if (value.startsWith('$skip ') || value.contains('x-google')) continue;
      }
    }
    out.add(line);
  }
  return out.join('\r\n');
}
