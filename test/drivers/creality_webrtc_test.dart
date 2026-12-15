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

  test('SDP fix drops the first video codec and x-google fmtp, like go2rtc', () {
    const answer = 'v=0\r\n'
        'a=group:BUNDLE 0\r\n'
        'm=video 9 UDP/TLS/RTP/SAVPF 96 102\r\n'
        'a=rtpmap:96 H264/90000\r\n'
        'a=fmtp:96 profile-level-id=42e01f\r\n'
        'a=rtpmap:102 H264/90000\r\n'
        'a=fmtp:102 packetization-mode=1;profile-level-id=42e01f\r\n'
        'a=fmtp:102 x-google-max-bitrate=2048\r\n'
        'a=recvonly\r\n';
    final fixed = fixCrealitySdp(answer);
    expect(fixed, contains('m=video 9 UDP/TLS/RTP/SAVPF 102\r\n'));
    expect(fixed, isNot(contains('a=rtpmap:96')));
    expect(fixed, isNot(contains('a=fmtp:96')));
    expect(fixed, isNot(contains('x-google')));
    expect(fixed, contains('a=rtpmap:102 H264/90000'));
    expect(fixed, contains('a=fmtp:102 packetization-mode=1'));
    expect(fixed, contains('a=group:BUNDLE 0'));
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
}
