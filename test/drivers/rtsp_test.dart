import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/drivers/camera/rtsp.dart';

void main() {
  final bambu = CameraConfig(
    id: 'printer:bambu-322',
    name: 'Camera',
    kind: CameraKind.rtsp,
    url: Uri.parse('rtsps://192.168.1.50:322/streaming/live/1'),
    secrets: const {'user': 'bblp', 'accessCode': 'ab:c/1@2'},
  );

  test('login goes into the play URL, encoded', () {
    expect(rtspPlayUrl(bambu).toString(), 'rtsps://bblp:ab%3Ac%2F1%402@192.168.1.50:322/streaming/live/1');
    expect(bambu.url.userInfo, isEmpty);
  });

  test('logins are redacted from log lines', () {
    expect(redactLogin('Opening rtsps://bblp:abc123@192.168.1.50:322/streaming/live/1'),
        'Opening rtsps://***@192.168.1.50:322/streaming/live/1');
    expect(redactLogin('rtsp://cam.local/ch0'), 'rtsp://cam.local/ch0');
  });

  test('no login leaves the URL alone', () {
    final c = CameraConfig(id: 'c', name: 'Wyze', kind: CameraKind.rtsp, url: Uri.parse('rtsp://cam.local/ch0'));
    expect(rtspPlayUrl(c), c.url);
  });

  test('user cameras save the user name but never the password', () {
    final c = CameraConfig(
      id: 'c1',
      name: 'Wyze',
      kind: CameraKind.rtsp,
      url: Uri.parse('rtsp://cam.local/ch0'),
      username: 'thingino',
    ).withSecrets(const {'user': 'thingino', 'password': 'secret'});
    final json = c.toJson();
    expect(json['username'], 'thingino');
    expect(json.toString(), isNot(contains('secret')));
    final back = CameraConfig.fromJson(json);
    expect(back.kind, CameraKind.rtsp);
    expect(back.username, 'thingino');
    expect(back.secrets, isEmpty);
    expect(c.passwordKey, 'camera.c1.password');
  });
}
