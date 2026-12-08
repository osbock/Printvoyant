import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Just enough MQTT 3.1.1 (QoS 0) for a Bambu printer: connect, subscribe,
/// publish, keep-alive. Bambu's broker is on the printer, over TLS.
class MiniMqtt {
  MiniMqtt._(this._socket) {
    _sub = _socket.listen(_onData, onError: _onError, onDone: _onDone, cancelOnError: true);
  }

  final Socket _socket;
  late final StreamSubscription<Uint8List> _sub;
  final _messages = StreamController<(String, Uint8List)>.broadcast();
  final _connack = Completer<int>();
  Uint8List _buf = Uint8List(0);
  Timer? _ping;
  int _packetId = 1;

  Stream<(String topic, Uint8List payload)> get messages => _messages.stream;

  /// Completes when the connection ends, with the error if there was one.
  Future<Object?> get done => _done.future;
  final _done = Completer<Object?>();

  /// Connects and logs in. Throws [MqttRefused] if the broker says no.
  static Future<MiniMqtt> connect(
    Socket socket, {
    required String clientId,
    required String user,
    required String password,
    Duration keepAlive = const Duration(seconds: 60),
  }) async {
    final m = MiniMqtt._(socket);
    final body = BytesBuilder()
      ..add(_str('MQTT'))
      ..add([4, 0xC2]) // protocol level 4, clean session + user + password
      ..add([keepAlive.inSeconds >> 8, keepAlive.inSeconds & 0xFF])
      ..add(_str(clientId))
      ..add(_str(user))
      ..add(_str(password));
    m._send(0x10, body.toBytes());
    final rc = await m._connack.future.timeout(const Duration(seconds: 10));
    if (rc != 0) {
      await m.close();
      throw MqttRefused(rc);
    }
    m._ping = Timer.periodic(keepAlive ~/ 2, (_) => m._send(0xC0, Uint8List(0)));
    return m;
  }

  void subscribe(String topic) {
    final id = _packetId++;
    _send(0x82, Uint8List.fromList([id >> 8, id & 0xFF, ..._str(topic), 0]));
  }

  void publish(String topic, String payload) =>
      _send(0x30, Uint8List.fromList([..._str(topic), ...utf8.encode(payload)]));

  Future<void> close() async {
    _ping?.cancel();
    try {
      _socket.add([0xE0, 0x00]);
      await _socket.flush();
    } catch (_) {}
    await _sub.cancel();
    _socket.destroy();
    _finish(null);
  }

  void _send(int type, Uint8List body) {
    final header = BytesBuilder()..addByte(type);
    var n = body.length;
    do {
      var d = n % 128;
      n ~/= 128;
      if (n > 0) d |= 0x80;
      header.addByte(d);
    } while (n > 0);
    _socket.add(header.toBytes());
    if (body.isNotEmpty) _socket.add(body);
  }

  void _onData(Uint8List chunk) {
    _buf = _buf.isEmpty ? chunk : (BytesBuilder(copy: false)..add(_buf)..add(chunk)).toBytes();
    while (true) {
      if (_buf.length < 2) return;
      var len = 0, mult = 1, i = 1;
      while (true) {
        if (i >= _buf.length) return; // length bytes not all here yet
        final d = _buf[i++];
        len += (d & 0x7F) * mult;
        mult *= 128;
        if (d & 0x80 == 0) break;
        if (i > 4) return _onError(const FormatException('bad MQTT length'));
      }
      if (_buf.length < i + len) return;
      final type = _buf[0];
      final body = Uint8List.sublistView(_buf, i, i + len);
      _handle(type, body);
      _buf = Uint8List.fromList(Uint8List.sublistView(_buf, i + len));
    }
  }

  void _handle(int type, Uint8List body) {
    switch (type >> 4) {
      case 2: // CONNACK
        if (!_connack.isCompleted) _connack.complete(body.length > 1 ? body[1] : 255);
      case 3: // PUBLISH
        final tlen = (body[0] << 8) | body[1];
        final topic = utf8.decode(body.sublist(2, 2 + tlen), allowMalformed: true);
        final qos = (type >> 1) & 3;
        final start = 2 + tlen + (qos > 0 ? 2 : 0);
        _messages.add((topic, Uint8List.fromList(body.sublist(start))));
    }
  }

  void _onError(Object e) {
    if (!_connack.isCompleted) _connack.completeError(e);
    _finish(e);
  }

  void _onDone() {
    if (!_connack.isCompleted) _connack.completeError(const SocketException('closed'));
    _finish(null);
  }

  void _finish(Object? error) {
    _ping?.cancel();
    if (!_done.isCompleted) _done.complete(error);
    if (!_messages.isClosed) _messages.close();
  }

  static Uint8List _str(String s) {
    final b = utf8.encode(s);
    return Uint8List.fromList([b.length >> 8, b.length & 0xFF, ...b]);
  }
}

class MqttRefused implements Exception {
  const MqttRefused(this.code);
  final int code;
  bool get badLogin => code == 4 || code == 5;
  @override
  String toString() => badLogin ? 'Wrong access code' : 'Printer refused the connection ($code)';
}
