import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../../core/config_schema.dart';
import '../../../core/models.dart';
import '../../../core/print_files.dart';
import '../../../core/printer_control.dart';
import '../../../core/printer_driver.dart';
import '../../../core/printer_status.dart';
import 'moonraker_files.dart';
import 'moonraker_mapper.dart';

/// Klipper printers through Moonraker (Snapmaker U1, Voron, K1...).
class MoonrakerDriver implements PrinterDriver {
  const MoonrakerDriver();

  @override
  String get id => 'moonraker';

  @override
  String get displayName => 'Klipper (Moonraker)';

  @override
  List<ConfigField> get configSchema => const [
        ConfigField(
          key: 'host',
          label: 'Address',
          type: ConfigFieldType.host,
          required: true,
          help: 'IP address or name, e.g. 192.168.1.50',
        ),
        ConfigField(
          key: 'port',
          label: 'Moonraker port',
          type: ConfigFieldType.port,
          defaultValue: 7125,
        ),
        ConfigField(
          key: 'webPort',
          label: 'Web port (cameras)',
          type: ConfigFieldType.port,
          defaultValue: 80,
          help: 'Where the web interface and webcam URLs are served',
        ),
        ConfigField(
          key: 'apiKey',
          label: 'API key',
          type: ConfigFieldType.secret,
          help: 'Only if Moonraker asks for one',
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
        Capability.thumbnails,
        Capability.builtInCamera,
      };

  @override
  List<String> get learnedKeys => const [];

  @override
  PrinterSession connect(PrinterConfig config) => MoonrakerSession(config);
}

class MoonrakerSession implements PrinterSession {
  MoonrakerSession(this.config, {http.Client? httpClient})
      : _http = httpClient ?? http.Client() {
    final host = config.host;
    final port = _port('port', 7125);
    _apiBase = Uri(scheme: 'http', host: host, port: port);
    _webBase = Uri(scheme: 'http', host: host, port: _port('webPort', 80), path: '/');
    _wsUri = Uri(scheme: 'ws', host: host, port: port, path: '/websocket');
    unawaited(_connect());
  }

  /// Whether sessions follow the toolhead's position (the panel app sets
  /// this; see subscriptionFor).
  static bool reportMotion = false;

  final PrinterConfig config;
  final http.Client _http;
  late final Uri _apiBase;
  late final Uri _webBase;
  late final Uri _wsUri;

  final _controller = StreamController<PrinterStatus>.broadcast();
  final _state = MoonrakerState();
  PrinterStatus _current = const PrinterStatus.connecting();
  final Set<Capability> _caps = {...const MoonrakerDriver().capabilities};

  WebSocketChannel? _ws;
  StreamSubscription? _wsSub;
  final _pending = <int, Completer<Object?>>{};
  int _nextId = 1;
  int _attempt = 0;
  Timer? _retry;
  Timer? _emitTimer;
  bool _disposed = false;

  static const _emitInterval = Duration(milliseconds: 500);

  int _port(String key, int fallback) {
    final v = config.settings[key];
    return v is int ? v : int.tryParse('$v') ?? fallback;
  }

  Map<String, String> get _headers => {
        if ((config.secrets['apiKey'] ?? '').isNotEmpty) 'X-Api-Key': config.secrets['apiKey']!,
      };

  @override
  Stream<PrinterStatus> get status => _controller.stream;

  @override
  PrinterStatus get current => _current;

  @override
  Set<Capability> get capabilities => _caps;

  @override
  Map<String, Object?> get learnedSettings => const {};

  @override
  Map<String, String> get imageHeaders => _headers;

  void _publish(PrinterStatus s) {
    _current = s;
    if (!_controller.isClosed) _controller.add(s);
  }

  /// Coalesces bursts of updates (the U1 sends several per second).
  void _scheduleEmit() {
    _emitTimer ??= Timer(_emitInterval, () {
      _emitTimer = null;
      _publish(_state.toStatus(apiBase: _apiBase));
    });
  }

  Future<void> _connect() async {
    if (_disposed) return;
    _publish(_current.copyWith(connection: PrinterConnection.connecting));
    try {
      final socket = await WebSocket.connect(_wsUri.toString(), headers: _headers)
          .timeout(const Duration(seconds: 8));
      socket.pingInterval = const Duration(seconds: 15);
      _ws = IOWebSocketChannel(socket);
      _wsSub = _ws!.stream.listen(_onMessage,
          onDone: _onClosed, onError: (_) => _onClosed(), cancelOnError: true);
      await _call('server.connection.identify', {
        'client_name': 'Printvoyant',
        'version': '0.1.0',
        'type': 'mobile',
        'url': 'https://github.com/osbock/Printvoyant',
      });
      _attempt = 0;
      await _initKlippy();
    } on WebSocketException catch (e) {
      final auth = e.message.contains('401') || e.message.contains('403');
      _fail(auth ? PrinterConnection.authError : PrinterConnection.offline, e.message);
    } catch (e) {
      _fail(PrinterConnection.offline, '$e');
    }
  }

  /// Subscribe to printer objects. Klipper may still be starting, in which
  /// case Moonraker sends notify_klippy_ready later.
  Future<void> _initKlippy() async {
    final info = await _call('server.info', {}) as Map;
    if (info['klippy_state'] != 'ready') {
      _state.merge({
        'webhooks': {'state': info['klippy_state'], 'state_message': 'Klipper is ${info['klippy_state']}'}
      });
      _publish(_state.toStatus(apiBase: _apiBase));
      return;
    }
    final list = await _call('printer.objects.list', {}) as Map;
    final objects = (list['objects'] as List).cast<String>();
    if (objects.where((o) => o.startsWith('extruder')).length > 1) _caps.add(Capability.multiTool);
    if (objects.contains('print_task_config')) _caps.add(Capability.filamentColors);
    if (objects.any((o) => o.contains('chamber') || o.contains('cavity'))) {
      _caps.add(Capability.chamberTemp);
    }
    _caps.addAll(const {
      Capability.home,
      Capability.jog,
      Capability.setTemps,
      Capability.speedFactor,
      Capability.motorsOff,
      Capability.clearJob,
      Capability.emergencyStop,
      Capability.restart,
    });
    if (objects.contains('exclude_object')) _caps.add(Capability.skipObjects);
    // Snapmaker U1's plate check and nozzle cleaning.
    if (objects.contains('bed_mesh') && objects.contains('print_task_config')) {
      _caps.add(Capability.levelBed);
    }
    // The U1's own SHAPER_CALIBRATE, which saves without restarting Klipper.
    if (objects.contains('gcode_macro SHAPER_CALIBRATE') &&
        objects.contains('print_task_config')) {
      _caps.add(Capability.calibrateVibration);
    }
    if (objects.contains('extruder_offset_calibration') &&
        objects.contains('gcode_macro _EXTRUDER_OFFSET_ACTION_PRESTART')) {
      _caps.add(Capability.calibrateOffsets);
    }
    if (objects.contains('fan') || objects.any((o) => o.startsWith('fan_generic '))) {
      _caps.add(Capability.fans);
    }
    // Snapmaker U1: the screen's filament load/unload macro and the
    // filament settings it edits (PANEL_SPEC §5.1).
    if (objects.contains('gcode_macro AUTO_FEEDING_BATCH')) _caps.add(Capability.filamentLoadUnload);
    if (objects.contains('print_task_config')) {
      _caps.addAll(const {Capability.filamentEdit, Capability.printOptions});
    }
    try {
      // Limits (max_temp), read once: they only change with the config.
      final cfg = await _call('printer.objects.query', {
        'objects': {
          'configfile': ['settings']
        }
      }) as Map;
      final settings = ((cfg['status'] as Map)['configfile'] as Map)['settings'];
      if (settings is Map) _state.settings = settings.cast<String, Object?>();
    } catch (_) {
      // Without limits the printer still refuses targets that are too high.
    }
    final res = await _call('printer.objects.subscribe',
        {'objects': subscriptionFor(objects, motion: reportMotion)}) as Map;
    _state.objects.clear();
    _state.merge((res['status'] as Map).cast<String, Object?>());
    if (_state.lightName != null) _caps.add(Capability.light);
    _publish(_state.toStatus(apiBase: _apiBase));
    unawaited(_refreshMetadata());
  }

  void _onMessage(dynamic raw) {
    final Map msg;
    try {
      msg = jsonDecode(raw as String) as Map;
    } catch (_) {
      return;
    }
    final id = msg['id'];
    if (id is int && _pending.containsKey(id)) {
      final c = _pending.remove(id)!;
      if (msg.containsKey('error')) {
        c.completeError(StateError('${(msg['error'] as Map?)?['message'] ?? msg['error']}'));
      } else {
        c.complete(msg['result']);
      }
      return;
    }
    switch (msg['method']) {
      case 'notify_status_update':
        final params = msg['params'] as List;
        final before = _state.fileName;
        _state.merge((params[0] as Map).cast<String, Object?>());
        if (_state.fileName != before) unawaited(_refreshMetadata());
        _scheduleEmit();
      case 'notify_klippy_ready':
        unawaited(_initKlippy().catchError((_) {}));
      case 'notify_klippy_shutdown' || 'notify_klippy_disconnected':
        _state.merge({
          'webhooks': {
            'state': msg['method'] == 'notify_klippy_shutdown' ? 'shutdown' : 'startup',
            'state_message': 'Klipper is not ready',
          }
        });
        _scheduleEmit();
    }
  }

  Future<Object?> _call(String method, Map<String, Object?> params,
      {Duration timeout = const Duration(seconds: 10)}) {
    final ws = _ws;
    if (ws == null) return Future.error(StateError('Not connected to the printer'));
    final id = _nextId++;
    final c = Completer<Object?>();
    _pending[id] = c;
    ws.sink.add(jsonEncode({'jsonrpc': '2.0', 'method': method, 'params': params, 'id': id}));
    return c.future.timeout(timeout, onTimeout: () {
      _pending.remove(id);
      throw TimeoutException('$method timed out');
    });
  }

  Future<void> _refreshMetadata() async {
    final file = _state.fileName;
    if (file == null || _state.metadataFor == file) return;
    try {
      final uri = _apiBase.replace(path: '/server/files/metadata', queryParameters: {'filename': file});
      final r = await _http.get(uri, headers: _headers).timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        _state.fileMetadata = ((jsonDecode(r.body) as Map)['result'] as Map).cast<String, Object?>();
        _state.metadataFor = file;
        _scheduleEmit();
      }
    } catch (_) {
      // Metadata is optional (thumbnail, estimate); try again on the next file change.
    }
  }

  @override
  Future<void> send(JobCommand command) async {
    // Klipper answers once the PAUSE / RESUME / CANCEL_PRINT macro has run.
    // It queues behind whatever G-code is running (homing, levelling,
    // heating), so that can take minutes: a slow answer is not a failure,
    // the next status update shows when it took effect.
    try {
      await _call(
        switch (command) {
          JobCommand.pause => 'printer.print.pause',
          JobCommand.resume => 'printer.print.resume',
          JobCommand.cancel => 'printer.print.cancel',
        },
        {},
        timeout: const Duration(seconds: 15),
      );
    } on TimeoutException {
      // Sent and queued.
    }
  }

  @override
  Future<void> control(ControlCommand command) async {
    switch (command) {
      case EmergencyStop():
        await _call('printer.emergency_stop', {});
        return;
      case FirmwareRestart():
        await _call('printer.firmware_restart', {});
        return;
      default:
    }
    final purifier = _state.purifierParams(command);
    if (purifier != null) {
      try {
        await _call('printer.control.purifier', purifier);
      } on StateError catch (e) {
        throw ControlRejected(e.message);
      }
      return;
    }
    final steps = _state.feedSteps(command);
    // Probing the whole bed takes about ten minutes.
    if (steps != null) {
      return _runSteps(steps,
          timeout: Duration(
              minutes: command is LevelBed || command is CalibrateVibration ? 20 : 5));
    }
    final script = _state.gcodeFor(command);
    if (script == null) return;
    try {
      // Klipper answers once the G-code has run: homing or a long move can
      // take a while, and it queues behind anything else running. A slow
      // answer is not a failure; the status shows when it took effect.
      await _call('printer.gcode.script', {'script': script},
          timeout: Duration(seconds: command is Home ? 120 : 30));
    } on TimeoutException {
      // Sent and queued.
    } on StateError catch (e) {
      // Klipper's own words ("Must home axis first", "Extrude below
      // minimum temp"), without the JSON-RPC wrapping.
      throw ControlRejected(e.message.replaceFirst(RegExp(r'^!!\s*'), ''));
    }
  }

  /// Runs [steps] one after the other; the last one (STOP) also after a
  /// failure. A step that outlasts its wait is still running on the
  /// printer, so nothing more is sent: STOP would cut it short.
  Future<void> _runSteps(List<String> steps,
      {Duration timeout = const Duration(minutes: 5)}) async {
    try {
      for (final step in steps.take(steps.length - 1)) {
        // Heating and feeding take a minute or two.
        await _call('printer.gcode.script', {'script': step},
            timeout: timeout);
      }
    } on TimeoutException {
      throw const ControlRejected('Still going on the printer: check its screen');
    } on StateError catch (e) {
      try {
        await _call('printer.gcode.script', {'script': steps.last});
      } catch (_) {}
      throw ControlRejected(e.message.replaceFirst(RegExp(r'^!!\s*'), ''));
    }
    await _call('printer.gcode.script', {'script': steps.last});
  }

  @override
  Future<List<PrintFile>> listFiles([String folder = '']) async {
    final uri = _apiBase.replace(
      path: '/server/files/directory',
      queryParameters: {
        'path': folder.isEmpty ? 'gcodes' : 'gcodes/$folder',
        'extended': 'true',
      },
    );
    // Usually ~0.1 s, but the U1 once took 15 s while busy.
    final http.Response r;
    try {
      r = await _http.get(uri, headers: _headers).timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw StateError('The printer took too long to answer. Try again.');
    }
    if (r.statusCode != 200) throw StateError('Could not list files (HTTP ${r.statusCode})');
    final result = ((jsonDecode(r.body) as Map)['result'] as Map).cast<String, Object?>();
    return filesFromDirectory(result, folder, _apiBase);
  }

  @override
  Future<PrintFile> fileDetails(PrintFile file) async => file;

  @override
  Future<void> startPrint(PrintFile file, {StartOptions? options}) async {
    // Moonraker refuses with an error message if the printer is busy.
    if (options != null && _caps.contains(Capability.printOptions)) {
      // As the U1's screen starts one (PANEL_SPEC §6.2).
      await _call('server.files.start_local_print',
          startLocalPrintParams(file.path, options, tools: current.tools.length),
          timeout: const Duration(seconds: 30));
      return;
    }
    await _call('printer.print.start', {'filename': file.path},
        timeout: const Duration(seconds: 30));
  }

  @override
  Future<void> deleteFile(PrintFile file) async {
    if (file.isFolder) throw StateError('Folders can\'t be deleted from here');
    await _call('server.files.delete_file', {'path': 'gcodes/${file.path}'},
        timeout: const Duration(seconds: 30));
  }

  @override
  Future<List<CameraConfig>> discoverCameras() async {
    try {
      final r = await _http
          .get(_apiBase.replace(path: '/server/webcams/list'), headers: _headers)
          .timeout(const Duration(seconds: 8));
      if (r.statusCode != 200) return const [];
      final webcams = ((jsonDecode(r.body) as Map)['result'] as Map)['webcams'] as List;
      final cams = camerasFromWebcams(webcams, _webBase);
      // RTSP entries are cameras the user added, not the printer's own.
      if (cams.every((c) => c.kind == CameraKind.rtsp)) {
        final own = await _monitorCamera() ?? await _crealityCamera();
        if (own != null) return [own, ...cams];
      }
      return cams;
    } catch (_) {
      return const [];
    }
  }

  /// A Creality K2's camera: WebRTC on port 8000, which Creality's Moonraker
  /// doesn't list. Only for printers with Creality's `prtouch` probe, so a
  /// port 8000 on someone else's printer is never taken for a camera.
  Future<CameraConfig?> _crealityCamera() async {
    try {
      final r = await _http
          .get(_apiBase.replace(path: '/printer/objects/list'), headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (r.statusCode != 200) return null;
      final objects = (((jsonDecode(r.body) as Map)['result'] as Map)['objects'] as List).cast<String>();
      if (!isCrealityPrinter(objects)) return null;
      final cam = crealityCamera(config.host);
      final page = await _http.get(cam.url.replace(path: '/')).timeout(const Duration(seconds: 5));
      return page.statusCode == 200 ? cam : null;
    } catch (_) {
      return null;
    }
  }

  /// The stock U1's chamber camera, if the printer keeps its still. It may
  /// stop being refreshed when idle; the view shows the picture's age.
  Future<CameraConfig?> _monitorCamera() async {
    final cam = monitorCamera(_apiBase, keepAwake: _startCameraMonitor);
    try {
      final r = await _http.head(cam.url, headers: _headers).timeout(const Duration(seconds: 5));
      return r.statusCode == 200 ? cam : null;
    } catch (_) {
      return null;
    }
  }

  /// Wakes the stock U1's camera (what Snapmaker's own apps do). Only over
  /// the WebSocket: over HTTP Moonraker answers "Method not found for
  /// transport HTTP". Snapmaker's agent wants a req_id of its own.
  Future<void> _startCameraMonitor() async {
    try {
      await _call('camera.start_monitor',
          {'domain': 'lan', 'interval': 0, 'req_id': DateTime.now().millisecondsSinceEpoch});
    } catch (_) {
      // Not connected, or not a stock U1: the still is still shown.
    }
  }

  void _onClosed() {
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(StateError('connection closed'));
    }
    _pending.clear();
    _fail(PrinterConnection.offline, 'Connection lost');
  }

  void _fail(PrinterConnection connection, String message) {
    _wsSub?.cancel();
    _wsSub = null;
    _ws?.sink.close();
    _ws = null;
    if (_disposed) return;
    _publish(_current.copyWith(connection: connection, message: message));
    // Back off 2, 4, 8... up to 30 s.
    final delay = Duration(seconds: min(30, 2 << min(_attempt, 4)));
    _attempt++;
    _retry?.cancel();
    _retry = Timer(delay, _connect);
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _retry?.cancel();
    _emitTimer?.cancel();
    await _wsSub?.cancel();
    await _ws?.sink.close();
    _http.close();
    await _controller.close();
  }
}
