import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/drivers/printer/moonraker/moonraker_mapper.dart';

const _dir = 'test/fixtures/moonraker/snapmaker_u1_paxx12';
final _api = Uri.parse('http://printer.example:7125');
final _web = Uri.parse('http://printer.example');

Map<String, Object?> _json(String name) =>
    jsonDecode(File('$_dir/$name').readAsStringSync()) as Map<String, Object?>;

MoonrakerState _stateFrom(String fixture) {
  final status = (_json(fixture)['result'] as Map)['status'] as Map<String, Object?>;
  return MoonrakerState()..merge(status);
}

void main() {
  group('U1 snapshots', () {
    test('idle after a finished job reads as finished, four tools with colours', () {
      final s = _stateFrom('printer_objects_query_idle.json').toStatus(apiBase: _api);
      expect(s.state, PrintState.finished);
      expect(s.job?.progress, 1.0);
      expect(s.job?.remaining, Duration.zero);
      expect(s.temps.map((t) => t.label),
          ['Tool 1', 'Tool 2', 'Tool 3', 'Tool 4', 'Bed', 'Chamber']);
      expect(s.temps.firstWhere((t) => t.id == 'chamber').target, isNull);
      expect(s.tools, hasLength(4));
      expect(s.tools.where((t) => t.active).single.index, 1); // extruder1
      expect(s.tools[2].filament?.type, 'PLA');
      expect(s.tools[2].filament?.colorArgb, 0xFFD81B60);
      expect(s.tools[0].filament?.colorArgb, 0xFF000000);
    });

    test('layer 0 while "printing" is preparing', () {
      final s = _stateFrom('printer_objects_query_printing.json').toStatus(apiBase: _api);
      expect(s.state, PrintState.preparing);
      expect(s.hasActiveJob, isTrue);
      expect(s.job?.totalLayers, 25);
      final bed = s.temps.firstWhere((t) => t.id == 'bed');
      expect(bed.target, 55);
    });

    test('mid-print: printing, layer 3 of 25, tool 3 active and hot', () {
      final s = _stateFrom('printer_objects_query_printing_mid.json').toStatus(apiBase: _api);
      expect(s.state, PrintState.printing);
      expect(s.job?.currentLayer, 3);
      expect(s.job?.totalLayers, 25);
      expect(s.job!.progress, inExclusiveRange(0, 1));
      expect(s.tools.where((t) => t.active).single.index, 2);
      final t3 = s.temps.firstWhere((t) => t.id == 'extruder2');
      expect(t3.actual, 220);
      expect(t3.heating, isTrue);
    });

    test('complete', () {
      final s = _stateFrom('printer_objects_query_complete.json').toStatus(apiBase: _api);
      expect(s.state, PrintState.finished);
      expect(s.hasActiveJob, isFalse);
    });
  });

  test('replaying the recorded print: preparing -> printing -> tool change -> finished', () {
    final log = _json('websocket_subscribe_print_run.json');
    final messages = (log['messages'] as List).cast<Map<String, Object?>>();
    final state = MoonrakerState();
    final initial = messages.firstWhere((m) => m['id'] == 2);
    state.merge(((initial['result'] as Map)['status'] as Map).cast<String, Object?>());

    final seenStates = <PrintState>[];
    final activeTools = <int>[];
    for (final m in messages.where((m) => m['method'] == 'notify_status_update')) {
      state.merge(((m['params'] as List)[0] as Map).cast<String, Object?>());
      final s = state.toStatus(apiBase: _api);
      if (seenStates.isEmpty || seenStates.last != s.state) seenStates.add(s.state);
      final active = s.tools.where((t) => t.active).map((t) => t.index).firstOrNull;
      if (active != null && (activeTools.isEmpty || activeTools.last != active)) {
        activeTools.add(active);
      }
    }
    expect(seenStates, [
      PrintState.finished, // previous job, before this one starts
      PrintState.preparing,
      PrintState.printing,
      PrintState.finished,
    ]);
    expect(activeTools, [1, 2, 1]); // parked on tool 2, red tool 3, white tool 2
  });

  test('subscription leaves out noisy and unneeded objects', () {
    final objects = ((_json('printer_objects_list.json')['result'] as Map)['objects'] as List)
        .cast<String>();
    final sub = subscriptionFor(objects);
    expect(sub.keys, containsAll(['print_stats', 'extruder3', 'temperature_sensor cavity']));
    expect(sub.keys, isNot(contains('idle_timeout')));
    expect(sub.keys.where((k) => k.startsWith('gcode_macro')), isEmpty);
    expect(sub['toolhead'], ['extruder', 'homed_axes']);
  });

  test('thumbnail URL uses the largest thumbnail', () {
    final meta = (_json('server_files_metadata.json')['result'] as Map).cast<String, Object?>();
    final state = _stateFrom('printer_objects_query_printing_mid.json')
      ..fileMetadata = meta
      ..metadataFor = 'job/part.gcode'
      ..merge({
        'print_stats': {'filename': 'job/part.gcode'}
      });
    final url = state.toStatus(apiBase: _api).job?.thumbnailUrl;
    expect(url?.path, startsWith('/server/files/gcodes/job/.thumbs/'));
    expect(url?.path, endsWith('-300x300.png'));
  });

  test('webcams: camera-streamer becomes WebRTC with MJPEG fallback on the web port, iframe is skipped', () {
    final cams = camerasFromWebcams(
        ((_json('server_webcams_list.json')['result'] as Map)['webcams'] as List), _web);
    expect(cams, hasLength(1));
    expect(cams.single.kind, CameraKind.mjpeg);
    expect(cams.single.url.toString(), 'http://printer.example/webcam/stream.mjpg');
    expect(cams.single.snapshotUrl.toString(), 'http://printer.example/webcam/snapshot.jpg');
    expect(cams.single.webrtcUrl.toString(), 'http://printer.example/webcam/webrtc');
    expect(cams.single.fromPrinter, isTrue);
  });

  test('webcams on stock U1: a user RTSP camera is kept as RTSP', () {
    final list = jsonDecode(File('test/fixtures/moonraker/snapmaker_u1_stock/server_webcams_list.json')
        .readAsStringSync()) as Map;
    final cams = camerasFromWebcams((list['result'] as Map)['webcams'] as List, _web);
    expect(cams, hasLength(1));
    expect(cams.single.kind, CameraKind.rtsp);
    expect(cams.single.url.toString(), 'rtsp://rtsp-cam.local:554/ch0');
    expect(cams.single.snapshotUrl, isNull);
    expect(cams.single.fromPrinter, isTrue);
  });

  test('stock U1 chamber camera: monitor.jpg through Moonraker', () {
    final cam = monitorCamera(_api);
    expect(cam.kind, CameraKind.snapshot);
    expect(cam.url.toString(), 'http://printer.example:7125/server/files/camera/monitor.jpg');
  });

  test('stock U1 chamber camera carries the wake call, also with its login', () async {
    var woken = 0;
    final cam = monitorCamera(_api, keepAwake: () async => woken++);
    await cam.keepAwake!();
    await cam.withSecrets(const {'user': 'x'}).keepAwake!();
    expect(woken, 2);
    expect(cam.toJson().containsKey('keepAwake'), isFalse);
  });

  test('K2 webcam entry (old Moonraker lists it as camera-streamer) becomes Creality WebRTC', () {
    final cams = camerasFromWebcams([
      {
        'name': 'K2 Plus camera',
        'service': 'webrtc-camerastreamer',
        'stream_url': 'http://192.168.1.50:8000/call/webrtc_local',
        'snapshot_url': '',
      }
    ], _web);
    expect(cams.single.kind, CameraKind.crealityWebrtc);
    expect(cams.single.url.toString(), 'http://192.168.1.50:8000/call/webrtc_local');
  });

  test('rgbaToArgb', () {
    expect(rgbaToArgb('D81B60FF'), 0xFFD81B60);
    expect(rgbaToArgb('FFFFFF80'), 0x80FFFFFF);
    expect(rgbaToArgb('#123456'), 0xFF123456);
    expect(rgbaToArgb('nope'), isNull);
  });
}
