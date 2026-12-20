import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../../core/config_schema.dart';
import '../../../core/models.dart';
import '../../../core/print_files.dart';
import '../../../core/printer_control.dart';
import '../../../core/printer_driver.dart';
import '../../../core/printer_status.dart';
import '../../../core/tls_pin.dart';
import 'bambu_files.dart';
import 'bambu_mapper.dart';
import 'mini_mqtt.dart';

/// Bambu Lab printers in LAN mode (A1, A1 mini, P1, X1...). Needs LAN mode
/// and Developer Mode on the printer (R11).
class BambuDriver implements PrinterDriver {
  const BambuDriver();

  @override
  String get id => 'bambu';

  @override
  String get displayName => 'Bambu Lab (LAN mode)';

  @override
  List<ConfigField> get configSchema => const [
    ConfigField(
      key: 'host',
      label: 'Address',
      type: ConfigFieldType.host,
      required: true,
      help: 'IP address, e.g. 192.168.1.60',
    ),
    ConfigField(
      key: 'accessCode',
      label: 'LAN access code',
      type: ConfigFieldType.secret,
      required: true,
      help:
          'On the printer: Settings → Network (LAN only mode). '
          'Turn on LAN mode and Developer Mode.',
    ),
  ];

  @override
  Set<Capability> get capabilities => const {
    Capability.pause,
    Capability.resume,
    Capability.cancel,
    Capability.files,
    Capability.startPrint,
    Capability.deleteFiles,
    Capability.layerInfo,
    Capability.builtInCamera,
  };

  @override
  List<String> get learnedKeys => const ['serial', 'certSha256'];

  @override
  PrinterSession connect(PrinterConfig config) => BambuSession(config);
}

class BambuSession implements PrinterSession {
  BambuSession(this.config) {
    // The model learned last time, so the camera choice (port 6000 or
    // RTSPS) doesn't depend on get_version answering within 5 s.
    _state.model = config.settings['model'] as String?;
    unawaited(_connect());
  }

  final PrinterConfig config;
  final _controller = StreamController<PrinterStatus>.broadcast();
  final _state = BambuState();
  PrinterStatus _current = const PrinterStatus.connecting();
  final Map<String, Object?> _learned = {};

  /// Every `print` message, for commands that wait for the printer's answer.
  final _printMessages = StreamController<Map<String, Object?>>.broadcast();
  BambuFiles? _filesStore;
  BambuFiles get _files =>
      _filesStore ??= BambuFiles(host: _host, accessCode: _code, pin: () => _pin);

  MiniMqtt? _mqtt;
  Timer? _retry;
  Timer? _emitTimer;
  int _attempt = 0;
  int _sequence = 10;
  bool _disposed = false;

  String get _host => config.host;
  String get _code => config.secrets['accessCode'] ?? '';
  String? get _pin =>
      (config.settings['certSha256'] as String?) ??
      _learned['certSha256'] as String?;
  String? get _serial =>
      (config.settings['serial'] as String?)?.isNotEmpty == true
      ? config.settings['serial'] as String
      : _learned['serial'] as String?;

  @override
  Stream<PrinterStatus> get status => _controller.stream;

  @override
  PrinterStatus get current => _current;

  @override
  Set<Capability> get capabilities => const BambuDriver().capabilities;

  @override
  Map<String, Object?> get learnedSettings => Map.unmodifiable(_learned);

  @override
  Map<String, String> get imageHeaders => const {};

  void _publish(PrinterStatus s) {
    _current = s;
    if (!_controller.isClosed) _controller.add(s);
  }

  void _scheduleEmit() {
    _emitTimer ??= Timer(const Duration(milliseconds: 500), () {
      _emitTimer = null;
      if (_state.hasReport) _publish(_state.toStatus());
    });
  }

  Future<void> _connect() async {
    if (_disposed) return;
    _publish(_current.copyWith(connection: PrinterConnection.connecting));
    try {
      final socket = await SecureSocket.connect(
        _host,
        8883,
        timeout: const Duration(seconds: 8),
        onBadCertificate: pinChecker(_pin, (cert) {
          _learned['certSha256'] ??= certSha256(cert);
          final cn = certCommonName(cert);
          if (cn != null) _learned['serial'] ??= cn;
        }),
      );
      final serial = _serial;
      if (serial == null) {
        throw StateError('Could not read the printer serial number');
      }
      final mqtt = await MiniMqtt.connect(
        socket,
        clientId: 'printvoyant-${Random().nextInt(1 << 30)}',
        user: 'bblp',
        password: _code,
      );
      _mqtt = mqtt;
      _attempt = 0;
      mqtt.messages.listen(_onMessage);
      unawaited(
        mqtt.done.then((_) {
          if (identical(_mqtt, mqtt)) _lost('Connection lost');
        }),
      );
      mqtt.subscribe('device/$serial/report');
      mqtt.publish(
        'device/$serial/request',
        jsonEncode({
          'pushing': {'command': 'pushall', 'sequence_id': '1'},
        }),
      );
      mqtt.publish(
        'device/$serial/request',
        jsonEncode({
          'info': {'command': 'get_version', 'sequence_id': '2'},
        }),
      );
    } on HandshakeException {
      _fail(
        PrinterConnection.error,
        const CertificateChanged().toString(),
        retry: false,
      );
    } on MqttRefused catch (e) {
      _fail(
        e.badLogin ? PrinterConnection.authError : PrinterConnection.error,
        e.badLogin ? 'Wrong access code, or LAN mode is off' : e.toString(),
        retry: !e.badLogin,
      );
    } catch (e) {
      _fail(
        PrinterConnection.offline,
        e is SocketException ? 'No answer from $_host' : '$e',
      );
    }
  }

  void _onMessage((String, List<int>) m) {
    final Object? msg;
    try {
      msg = jsonDecode(utf8.decode(m.$2, allowMalformed: true));
    } catch (_) {
      return;
    }
    if (msg is! Map) return;
    final print = msg['print'];
    if (print is Map) {
      if (!_printMessages.isClosed) _printMessages.add(print.cast<String, Object?>());
      _state.merge(print.cast<String, Object?>());
      _scheduleEmit();
    }
    final info = msg['info'];
    if (info is Map && info['command'] == 'get_version') {
      _state.readVersion(info.cast<String, Object?>());
      if (_state.model != null) _learned['model'] = _state.model;
      _scheduleEmit();
    }
  }

  void _lost(String why) {
    _mqtt = null;
    _fail(PrinterConnection.offline, why);
  }

  void _fail(PrinterConnection c, String message, {bool retry = true}) {
    final m = _mqtt;
    _mqtt = null;
    unawaited(m?.close());
    if (_disposed) return;
    _publish(_current.copyWith(connection: c, message: message));
    if (!retry) return;
    final delay = Duration(seconds: min(30, 2 << min(_attempt, 4)));
    _attempt++;
    _retry?.cancel();
    _retry = Timer(delay, _connect);
  }

  @override
  Future<void> control(ControlCommand command) async =>
      throw const ControlRejected('Not available for this printer yet');

  @override
  Future<void> send(JobCommand command) async {
    final mqtt = _mqtt;
    final serial = _serial;
    if (mqtt == null || serial == null) {
      throw StateError('Not connected to the printer');
    }
    // The printer doesn't answer these; the next report shows the new state.
    // Needs Developer Mode (R11), or the printer ignores them.
    mqtt.publish(
      'device/$serial/request',
      jsonEncode({
        'print': {
          'command': switch (command) {
            JobCommand.pause => 'pause',
            JobCommand.resume => 'resume',
            JobCommand.cancel => 'stop',
          },
          'param': '',
          'sequence_id': '${_sequence++}',
        },
      }),
    );
  }

  @override
  Future<List<PrintFile>> listFiles([String folder = '']) => _files.list(folder);

  @override
  Future<PrintFile> fileDetails(PrintFile file) => _files.details(file);

  @override
  Future<void> deleteFile(PrintFile file) => _files.delete(file);

  @override
  Future<void> startPrint(PrintFile file, {StartOptions? options}) async {
    final mqtt = _mqtt;
    final serial = _serial;
    if (mqtt == null || serial == null) {
      throw StateError('Not connected to the printer');
    }
    var f = file;
    if (f.path.toLowerCase().endsWith('.3mf') && f.filaments.isEmpty) {
      f = await fileDetails(f); // which filaments, for the AMS mapping
    }
    final tools = f.filaments.map((x) => x.tool);
    final seq = '${_sequence++}';
    final answer = _printMessages.stream
        .where((m) =>
            (m['command'] == 'project_file' || m['command'] == 'gcode_file') &&
                m['sequence_id'] == seq ||
            m['gcode_state'] == 'PREPARE' ||
            m['gcode_state'] == 'RUNNING')
        .first
        .timeout(const Duration(seconds: 20));
    mqtt.publish(
      'device/$serial/request',
      jsonEncode(startCommand(
        f,
        useAms: _state.hasAms,
        projectFilaments: tools.isEmpty ? 1 : tools.reduce(max) + 1,
        sequenceId: seq,
      )),
    );
    final Map<String, Object?> m;
    try {
      m = await answer;
    } on TimeoutException {
      return; // sent; the printer may still start (status will show it)
    }
    final result = '${m['result'] ?? ''}'.toLowerCase();
    if (result.isNotEmpty && result != 'success') {
      throw StateError('The printer refused: ${m['reason'] ?? m['result']}');
    }
  }

  @override
  Future<List<CameraConfig>> discoverCameras() async {
    // Wait briefly for get_version, which tells us the model.
    for (var i = 0; i < 20 && _state.model == null && !_disposed; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (_state.model != null && !_state.usesJpegCamera) {
      // X1/H2: RTSPS on port 322, same certificate as MQTT, so the same pin.
      // Needs "LAN Mode Liveview" on in the printer's settings.
      return [
        CameraConfig(
          id: 'printer:bambu-322',
          name: 'Camera',
          kind: CameraKind.rtsp,
          url: Uri(
            scheme: 'rtsps',
            host: _host,
            port: 322,
            path: '/streaming/live/1',
          ),
          fromPrinter: true,
          secrets: {'user': 'bblp', 'accessCode': _code},
          pinSha256: _pin,
        ),
      ];
    }
    return [
      CameraConfig(
        id: 'printer:bambu-6000',
        name: 'Camera',
        kind: CameraKind.bambuJpeg,
        url: Uri(scheme: 'bambu', host: _host, port: 6000),
        fromPrinter: true,
        secrets: {'user': 'bblp', 'accessCode': _code},
        pinSha256: _pin,
      ),
    ];
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _retry?.cancel();
    _emitTimer?.cancel();
    final m = _mqtt;
    _mqtt = null;
    await m?.close();
    await _filesStore?.close();
    await _printMessages.close();
    await _controller.close();
  }
}
