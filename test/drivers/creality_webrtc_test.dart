import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/drivers/camera/creality_webrtc.dart';
import 'package:printvoyant/drivers/printer/moonraker/moonraker_mapper.dart';

void main() {
  test('offer is base64 of {"type":"offer","sdp":…}', () {
    final body = crealityEncode('v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n');
    final j = jsonDecode(utf8.decode(base64.decode(body))) as Map;
    expect(j, {'type': 'offer', 'sdp': 'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'});
  });

  test('answer SDP comes out of the base64 JSON reply', () {
    final reply = base64.encode(utf8.encode(jsonEncode({'type': 'answer', 'sdp': 'v=0\r\n'})));
    expect(crealityDecode('$reply\n'), 'v=0\r\n');
    expect(() => crealityDecode(base64.encode(utf8.encode('{}'))), throwsFormatException);
  });

  // A libwebrtc offer: VP8 first, H264 further down (as iOS makes it).
  const offer = 'v=0\r\n'
      'a=group:BUNDLE 0\r\n'
      'm=video 9 UDP/TLS/RTP/SAVPF 96 97 102 103 104 106\r\n'
      'a=mid:0\r\n'
      'a=sendrecv\r\n'
      'a=rtpmap:96 VP8/90000\r\n'
      'a=rtcp-fb:96 nack\r\n'
      'a=rtpmap:97 rtx/90000\r\n'
      'a=fmtp:97 apt=96\r\n'
      'a=rtpmap:102 H264/90000\r\n'
      'a=rtcp-fb:102 nack pli\r\n'
      'a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42001f\r\n'
      'a=rtpmap:103 rtx/90000\r\n'
      'a=fmtp:103 apt=102\r\n'
      'a=rtpmap:104 H264/90000\r\n'
      'a=fmtp:104 level-asymmetry-allowed=1;packetization-mode=0;profile-level-id=42e01f\r\n'
      'a=rtpmap:106 H264/90000\r\n'
      'a=fmtp:106 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f\r\n'
      'a=candidate:1 1 udp 2122260223 192.168.1.20 50000 typ host\r\n';

  test('offer to the camera carries one H264: packetization-mode 1, baseline 42e01f', () {
    final o = crealityOffer(offer)!;
    expect(o.payloadType, '106');
    expect(o.sdp, contains('m=video 9 UDP/TLS/RTP/SAVPF 106\r\n'));
    expect(o.sdp, contains('a=rtpmap:106 H264/90000'));
    expect(o.sdp, isNot(contains('VP8')));
    expect(o.sdp, isNot(contains('a=rtpmap:102')));
    expect(o.sdp, isNot(contains('apt=')));
    expect(o.sdp, contains('a=candidate:1 1 udp'));
    expect(o.sdp, contains('a=sendrecv'));
    expect(crealityOffer(offer.replaceAll('H264', 'AV1')), isNull);
  });

  test('on iOS (96 = H264 High, 98 = baseline) the camera gets 98', () {
    // As the iOS Simulator's libwebrtc offers it (flutter_webrtc 1.7).
    const ios = 'v=0\r\n'
        'm=video 9 UDP/TLS/RTP/SAVPF 96 97 98 99 100\r\n'
        'a=rtpmap:96 H264/90000\r\n'
        'a=fmtp:96 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=640c34\r\n'
        'a=rtpmap:97 rtx/90000\r\n'
        'a=fmtp:97 apt=96\r\n'
        'a=rtpmap:98 H264/90000\r\n'
        'a=fmtp:98 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e034\r\n'
        'a=rtpmap:99 rtx/90000\r\n'
        'a=fmtp:99 apt=98\r\n'
        'a=rtpmap:100 VP8/90000\r\n';
    final o = crealityOffer(ios)!;
    expect(o.payloadType, '98');
    expect(o.sdp, contains('m=video 9 UDP/TLS/RTP/SAVPF 98\r\n'));
  });

  test('answer keeps only the payload type we offered', () {
    // A K2 Plus answer to a PT 102 offer (creality-cfs-bridge docs/CAMERA.md).
    const answer = 'v=0\r\n'
        'a=msid-semantic:WMS *\r\n'
        'a=group:BUNDLE 0\r\n'
        'm=video 9 UDP/TLS/RTP/SAVPF 96 102\r\n'
        'a=rtcp-fb:102 nack\r\n'
        'a=fmtp:96 profile-level-id=42e01f;level-asymmetry-allowed=1\r\n'
        'a=fmtp:102 profile-level-id=42e01f;packetization-mode=1;level-asymmetry-allowed=1\r\n'
        'a=fmtp:102 x-google-max-bitrate=6000;x-google-min-bitrate=2000\r\n'
        'a=rtpmap:96 H264/90000\r\n'
        'a=rtpmap:102 H264/90000\r\n'
        'a=ssrc:1 cname:pear\r\n'
        'a=sendonly\r\n'
        'a=candidate:1 1 UDP 2015363327 192.168.1.50 56051 typ host\r\n';
    final fixed = keepOnlyPayload(answer, '102');
    expect(fixed, contains('m=video 9 UDP/TLS/RTP/SAVPF 102\r\n'));
    expect(fixed, isNot(contains('a=rtpmap:96')));
    expect(fixed, isNot(contains('a=fmtp:96')));
    expect(fixed, contains('a=rtpmap:102 H264/90000'));
    expect(fixed, contains('a=ssrc:1 cname:pear'));
    expect(fixed, contains('a=candidate:1 1 UDP'));
  });

  test('K2 is recognised by its prtouch probe; the U1 is not', () {
    // From a K2 Pro capture (2026-12-15).
    expect(isCrealityPrinter(['box', 'prtouch_v3', 'heater_generic chamber_heater']), isTrue);
    expect(isCrealityPrinter(['print_task_config', 'temperature_sensor cavity']), isFalse);
  });

  test('K2 camera points at port 8000', () {
    final cam = crealityCamera('192.168.1.50');
    expect(cam.kind, CameraKind.crealityWebrtc);
    expect(cam.url.toString(), 'http://192.168.1.50:8000/call/webrtc_local');
    expect(cam.snapshotUrl, isNull);
  });

  test('iPhone offer with audio: the answer gets the audio back, rejected', () {
    // Shape of a tester's iPhone offer (build 10) and their K2 Pro's answer.
    const offer = 'v=0\r\n'
        'o=- 1 2 IN IP4 127.0.0.1\r\n'
        's=-\r\n'
        't=0 0\r\n'
        'a=group:BUNDLE 0 1\r\n'
        'm=video 55215 UDP/TLS/RTP/SAVPF 98\r\n'
        'a=mid:0\r\n'
        'a=sendrecv\r\n'
        'a=rtpmap:98 H264/90000\r\n'
        'm=audio 60291 UDP/TLS/RTP/SAVPF 111 63 9 0 8\r\n'
        'a=mid:1\r\n'
        'a=recvonly\r\n'
        'a=rtpmap:111 opus/48000/2\r\n'
        'a=rtpmap:0 PCMU/8000\r\n';
    const answer = 'v=0\r\n'
        'o=- 1495799811084970 1495799811084970 IN IP4 0.0.0.0\r\n'
        's=-\r\n'
        't=0 0\r\n'
        'a=msid-semantic:WMS *\r\n'
        'a=group:BUNDLE 0\r\n'
        'm=video 9 UDP/TLS/RTP/SAVPF 96 98\r\n'
        'a=rtpmap:98 H264/90000\r\n'
        'a=ssrc:1 cname:pear\r\n'
        'c=IN IP4 0.0.0.0\r\n'
        'a=sendonly\r\n'
        'a=mid:0\r\n'
        'a=ice-ufrag:zqva\r\n'
        'a=ice-pwd:orbX6rlppRe2cYLiT2D6aM\r\n'
        'a=fingerprint:sha-256 C5:1A\r\n'
        'a=setup:passive\r\n'
        'a=candidate:1 1 UDP 2015363327 192.0.2.20 33733 typ host\r\n';
    final fixed = answerEveryOfferSection(offer, answer);
    final mLines = fixed.split('\r\n').where((l) => l.startsWith('m=')).toList();
    expect(mLines, ['m=video 9 UDP/TLS/RTP/SAVPF 96 98', 'm=audio 0 UDP/TLS/RTP/SAVPF 111']);
    final audio = fixed.substring(fixed.indexOf('m=audio'));
    expect(audio, contains('a=mid:1\r\n'));
    expect(audio, contains('a=inactive\r\n'));
    expect(audio, contains('a=rtpmap:111 opus/48000/2\r\n'));
    expect(audio, contains('a=ice-ufrag:zqva\r\n'));
    expect(fixed, startsWith('v=0\r\n'));
    expect(fixed, contains('a=candidate:1 1 UDP 2015363327 192.0.2.20 33733 typ host'));
    // Still cut to one payload type for the fallback.
    expect(keepOnlyPayload(fixed, '98'), contains('m=video 9 UDP/TLS/RTP/SAVPF 98\r\n'));
  });

  test('an answer that covers the offer is left alone', () {
    const offer = 'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 98\r\na=mid:0\r\n';
    const answer = 'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96 98\r\na=mid:0\r\n';
    expect(answerEveryOfferSection(offer, answer), answer);
  });
}
