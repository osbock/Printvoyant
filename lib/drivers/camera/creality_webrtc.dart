import 'dart:async';
import 'dart:convert';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;

import 'camera_streamer_webrtc.dart';
import 'frame_source.dart';

/// WebRTC from Creality K2-series printers (K2, K2 Plus, K2 Pro), whose
/// camera has no MJPEG, snapshot or RTSP: only WebRTC on port 8000.
///
/// Signalling, as CrealityPrint does it (its source, via
/// github.com/jscottdouglas/creality-cfs-bridge docs/CAMERA.md, and go2rtc):
/// one POST to `http://<printer>:8000/call/webrtc_local` whose body is
/// base64(JSON `{"type":"offer","sdp":…}`), with all ICE candidates in the
/// offer (no trickle). The reply is base64(JSON) with the answer in `sdp`.
/// No login. The camera (libpeer) needs:
/// - a **sendrecv** video transceiver: with recvonly it never sends a frame;
/// - an offer carrying **one H264 codec**: it copies that payload type into
///   its answer (next to a fixed 96), and reads garbage from anything else.
///   Only the copy POSTed is cut down; the local description stays whole.
/// - no stream id in its answer, so the track may come with no stream.
/// - it answers the video section only. On an iPhone the offer also has a
///   recvonly audio section, and libwebrtc refuses an answer that leaves
///   one out ("order of m-lines"), so the answer gets that section back,
///   rejected (port 0).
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
    pc.onTrack = (event) async {
      if (event.track.kind != 'video' || _stream.isCompleted) return;
      if (event.streams.isNotEmpty) {
        _stream.complete(event.streams.first);
        return;
      }
      // The answer has no a=msid: put the track in a stream of our own.
      final stream = await createLocalMediaStream('creality');
      await stream.addTrack(event.track);
      if (!_stream.isCompleted) _stream.complete(stream);
    };
    await pc.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.SendRecv),
    );
    await pc.setLocalDescription(await pc.createOffer());
    // The printer takes no trickled candidates: wait until they are all in
    // the offer. Host candidates on a LAN come in well under a second.
    await gathered.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    if (_closed) throw StateError('closed');
    final offer = (await pc.getLocalDescription())!;
    final h264 = crealityOffer(offer.sdp!);
    if (h264 == null) throw StateError('No H.264 video on this device');

    final r = await _http
        .post(
          url,
          // Sic: go2rtc sends this, and the printer is known to accept it.
          headers: const {'Content-Type': 'plain/text'},
          body: crealityEncode(h264.sdp),
        )
        .timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) {
      throw StateError('WebRTC signalling: HTTP ${r.statusCode}');
    }
    final reply = crealityDecode(r.body);
    if (_closed) throw StateError('closed');
    final answer = answerEveryOfferSection(offer.sdp!, reply);
    try {
      await pc.setRemoteDescription(RTCSessionDescription(answer, 'answer'));
    } catch (first) {
      // The answer also lists H264 at 96, which may clash with what 96 is
      // in our offer: keep only the payload type we asked for.
      try {
        await pc.setRemoteDescription(
          RTCSessionDescription(keepOnlyPayload(answer, h264.payloadType), 'answer'),
        );
      } catch (second) {
        throw CameraHttpError(
          'Camera answer refused',
          detail: 'The phone could not use the camera\'s WebRTC answer.\n\n'
              'As sent: $first\n\n'
              'Payload type ${h264.payloadType} only: $second\n\n'
              '--- Offer sent to the camera ---\n${h264.sdp}\n\n'
              '--- Camera answer ---\n$reply',
        );
      }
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

/// Our offer cut down to one H264 codec for the camera, and its payload
/// type; null if the offer has no usable H264. Prefers packetization-mode=1
/// and (constrained) baseline, as the camera sends, and not 96.
({String sdp, String payloadType})? crealityOffer(String sdp) {
  final lines = sdp.split(RegExp(r'\r?\n'));
  final h264 = <String>[];
  for (final l in lines) {
    final m = RegExp(r'^a=rtpmap:(\d+) H264/90000', caseSensitive: false).firstMatch(l);
    if (m != null) {
      final pt = int.parse(m[1]!);
      if (pt >= 96 && pt <= 127) h264.add(m[1]!);
    }
  }
  if (h264.isEmpty) return null;
  String fmtp(String pt) => lines.firstWhere((l) => l.startsWith('a=fmtp:$pt '), orElse: () => '');
  // The camera sends constrained baseline (42e01f) with packetization-mode=1,
  // and always lists its own H264 at 96 too: avoid 96 if anything else fits.
  int score(String pt) {
    final f = fmtp(pt).toLowerCase();
    final profile = RegExp(r'profile-level-id=([0-9a-f]{4})').firstMatch(f)?[1];
    return (f.contains('packetization-mode=1') ? 8 : 0) +
        (profile == '42e0' ? 4 : profile == '4200' ? 2 : 0) +
        (pt != '96' ? 1 : 0);
  }
  final best = h264.reduce((a, b) => score(b) > score(a) ? b : a);
  return (sdp: keepOnlyPayload(sdp, best), payloadType: best);
}

/// [sdp] with only payload type [pt] in its first video section: the other
/// formats leave the m= line, with their rtpmap, fmtp and rtcp-fb lines.
String keepOnlyPayload(String sdp, String pt) {
  final out = <String>[];
  var inVideo = false;
  var done = false;
  for (final line in sdp.split(RegExp(r'\r?\n'))) {
    if (line.startsWith('m=')) {
      inVideo = !done && line.startsWith('m=video');
      if (inVideo) {
        done = true;
        final parts = line.split(' ');
        if (parts.length > 3) {
          out.add([...parts.take(3), pt].join(' '));
          continue;
        }
      }
    }
    if (inVideo) {
      final m = RegExp(r'^a=(rtpmap|fmtp|rtcp-fb):(\d+)[ ]').firstMatch(line);
      if (m != null && m[2] != pt) continue;
    }
    out.add(line);
  }
  return out.join('\r\n');
}

/// [answer] with a section for every section of [offer], in the offer's
/// order: a camera that answers only its video leaves out the others (the
/// iPhone's recvonly audio), and libwebrtc refuses such an answer. Those
/// come back rejected: port 0, inactive.
String answerEveryOfferSection(String offer, String answer) {
  final o = _sdpSections(offer);
  final a = _sdpSections(answer);
  String? mid(List<String> section) {
    for (final l in section) {
      if (l.startsWith('a=mid:')) return l.substring(6).trim();
    }
    return null;
  }

  final byMid = {for (final s in a.sections) mid(s): s};
  if (o.sections.length <= a.sections.length ||
      a.sections.any((s) => mid(s) == null) ||
      o.sections.any((s) => mid(s) == null)) {
    return answer;
  }
  // ICE and DTLS lines from the camera's own section, so the rejected ones
  // still read as complete to a strict parser.
  final transport = [
    for (final l in a.sections.first)
      if (RegExp(r'^a=(ice-ufrag|ice-pwd|fingerprint|setup):').hasMatch(l)) l,
  ];
  final out = [...a.header];
  for (final s in o.sections) {
    final m = mid(s)!;
    final answered = byMid[m];
    if (answered != null) {
      out.addAll(answered);
      continue;
    }
    final mLine = s.first.split(' ');
    final pt = mLine.length > 3 ? mLine[3] : '0';
    out.addAll([
      '${mLine[0]} 0 ${mLine.length > 2 ? mLine[2] : 'UDP/TLS/RTP/SAVPF'} $pt',
      'c=IN IP4 0.0.0.0',
      ...s.where((l) => l.startsWith('a=rtpmap:$pt ')),
      ...transport,
      'a=mid:$m',
      'a=inactive',
      'a=rtcp-mux',
    ]);
  }
  return '${out.join('\r\n')}\r\n';
}

/// Session lines, then one list of lines per m= section; blank lines dropped.
({List<String> header, List<List<String>> sections}) _sdpSections(String sdp) {
  final header = <String>[];
  final sections = <List<String>>[];
  for (final l in sdp.split(RegExp(r'\r?\n'))) {
    if (l.isEmpty) continue;
    if (l.startsWith('m=')) {
      sections.add([l]);
    } else if (sections.isEmpty) {
      header.add(l);
    } else {
      sections.last.add(l);
    }
  }
  return (header: header, sections: sections);
}
