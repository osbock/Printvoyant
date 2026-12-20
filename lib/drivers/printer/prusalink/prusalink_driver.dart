import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../../../core/config_schema.dart';
import '../../../core/digest_auth.dart';
import '../../../core/host_resolver.dart';
import '../../../core/models.dart';
import '../../../core/print_files.dart';
import '../../../core/printer_control.dart';
import '../../../core/printer_driver.dart';
import '../../../core/printer_status.dart';
import 'prusalink_files.dart';
import 'prusalink_mapper.dart';

/// Prusa printers through PrusaLink (MK4, MK3.9, Core One, XL, MINI).
/// PrusaLink has no push, so this polls.
class PrusaLinkDriver implements PrinterDriver {
  const PrusaLinkDriver();

  @override
  String get id => 'prusalink';

  @override
  String get displayName => 'Prusa (PrusaLink)';

  @override
  List<ConfigField> get configSchema => const [
        ConfigField(
          key: 'host',
          label: 'Address',
          type: ConfigFieldType.host,
          required: true,
          help: 'IP address or name, e.g. prusa.local',
        ),
        ConfigField(
          key: 'apiKey',
          label: 'API key',
          type: ConfigFieldType.secret,
          help: 'On the printer: Settings → Network → PrusaLink. '
              'Or leave empty and use the user and password below.',
        ),
        ConfigField(key: 'username', label: 'User (if no API key)', type: ConfigFieldType.text),
        ConfigField(key: 'password', label: 'Password (if no API key)', type: ConfigFieldType.secret),
      ];

  @override
  Set<Capability> get capabilities => const {
        Capability.pause,
        Capability.resume,
        Capability.cancel,
        Capability.files,
        Capability.startPrint,
        Capability.deleteFiles,
        Capability.thumbnails,
      };

  @override
  List<String> get learnedKeys => const [];

  @override
  PrinterSession connect(PrinterConfig config) => PrusaLinkSession(config);
}

class PrusaLinkSession implements PrinterSession {
  PrusaLinkSession(this.config, {http.Client? client})
      : _http = client ?? http.Client(),
        _resolver = HostResolver(config.host) {
    final user = (config.settings['username'] as String?)?.trim() ?? '';
    if (_apiKey.isEmpty && user.isNotEmpty) {
      _digest = DigestAuth(user, config.secrets['password'] ?? '');
    }
    unawaited(_poll());
  }

  final PrinterConfig config;
  final http.Client _http;
  final HostResolver _resolver;
  DigestAuth? _digest;

  final _controller = StreamController<PrinterStatus>.broadcast();
  final _state = PrusaLinkState();
  PrinterStatus _current = const PrinterStatus.connecting();
  Uri _base = Uri();
  Timer? _timer;
  DateTime _materialAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _failures = 0;
  bool _disposed = false;

  static const _interval = Duration(seconds: 3);

  String get _apiKey => config.secrets['apiKey'] ?? '';

  @override
  Stream<PrinterStatus> get status => _controller.stream;

  @override
  PrinterStatus get current => _current;

  @override
  Set<Capability> get capabilities => const PrusaLinkDriver().capabilities;

  @override
  Map<String, Object?> get learnedSettings => const {};

  @override
  Map<String, String> get imageHeaders => {if (_apiKey.isNotEmpty) 'X-Api-Key': _apiKey};

  void _publish(PrinterStatus s) {
    _current = s;
    if (!_controller.isClosed) _controller.add(s);
  }

  Future<void> _poll() async {
    if (_disposed) return;
    try {
      _base = Uri(scheme: 'http', host: await _resolver.address());
      final st = await _get('/api/v1/status');
      _state.status = (jsonDecode(st.body) as Map).cast<String, Object?>();
      final printerState = ((_state.status['printer'] as Map?)?['state'] as String? ?? '').toUpperCase();
      if (_state.status['job'] != null || printerState != 'IDLE') {
        final job = await _get('/api/v1/job', allow204: true);
        _state.job = job.statusCode == 204 ? null : (jsonDecode(job.body) as Map).cast<String, Object?>();
      } else {
        _state.job = null;
      }
      if (DateTime.now().difference(_materialAt) > const Duration(seconds: 30)) {
        _materialAt = DateTime.now();
        try {
          final p = await _get('/api/printer');
          final t = (jsonDecode(p.body) as Map)['telemetry'];
          _state.material = t is Map ? t['material'] as String? : null;
        } catch (_) {
          // Legacy endpoint; filament type is optional.
        }
      }
      _failures = 0;
      _publish(_state.toStatus(base: _base));
    } on _AuthFailed catch (e) {
      _publish(_current.copyWith(connection: PrinterConnection.authError, message: e.message));
      _failures++;
    } catch (e) {
      _failures++;
      if (_failures >= 2) _resolver.forget();
      _publish(_current.copyWith(
          connection: PrinterConnection.offline,
          message: e is TimeoutException ? 'No answer from ${config.host}' : '$e'));
    }
    if (_disposed) return;
    final delay = _failures == 0 ? _interval : Duration(seconds: min(30, 3 * _failures));
    _timer = Timer(delay, _poll);
  }

  Future<http.Response> _get(String path, {bool allow204 = false}) =>
      _request('GET', path, allow204: allow204);

  Future<http.Response> _request(String method, String path,
      {bool allow204 = false, Duration timeout = const Duration(seconds: 8)}) async {
    final uri = _base.replace(path: path);
    Map<String, String> headers() => {
          if (_apiKey.isNotEmpty) 'X-Api-Key': _apiKey,
          if (_digest?.hasChallenge ?? false) 'Authorization': _digest!.header(method, path),
        };
    Future<http.Response> go() async {
      final req = http.Request(method, uri)..headers.addAll(headers());
      return http.Response.fromStream(await _http.send(req));
    }

    var r = await go().timeout(timeout);
    if (r.statusCode == 401 && _digest != null && _digest!.readChallenge(r.headers['www-authenticate'])) {
      r = await go().timeout(timeout);
    }
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw _AuthFailed(_apiKey.isEmpty && _digest == null
          ? 'PrusaLink needs an API key, or a user and password'
          : 'PrusaLink did not accept the login');
    }
    if (r.statusCode == 204 && allow204) return r;
    if (r.statusCode == 409) {
      throw StateError('The printer refused: not possible in its current state');
    }
    if (r.statusCode != 200) throw StateError('HTTP ${r.statusCode} for $path');
    return r;
  }

  @override
  Future<void> control(ControlCommand command) async =>
      throw const ControlRejected('Not available for this printer yet');

  @override
  Future<void> send(JobCommand command) async {
    final id = _state.job?['id'];
    if (id == null) throw StateError('No print job on the printer');
    final path = switch (command) {
      JobCommand.pause => '/api/v1/job/$id/pause',
      JobCommand.resume => '/api/v1/job/$id/resume',
      JobCommand.cancel => '/api/v1/job/$id',
    };
    await _request(command == JobCommand.cancel ? 'DELETE' : 'PUT', path, allow204: true);
  }

  String? _storage;

  /// The storage files live on (`usb` on the MK3.9S; `local` on some).
  Future<String> _storagePath() async {
    if (_storage != null) return _storage!;
    final r = await _request('GET', '/api/v1/storage');
    final list = (jsonDecode(r.body) as Map)['storage_list'] as List? ?? const [];
    for (final s in list.whereType<Map>()) {
      if (s['available'] == true && s['path'] is String) {
        return _storage = (s['path'] as String).replaceAll('/', '');
      }
    }
    throw StateError('No storage on the printer (is the USB stick in?)');
  }

  Future<void> _ensureBase() async {
    if (_base.host.isEmpty) _base = Uri(scheme: 'http', host: await _resolver.address());
  }

  @override
  Future<List<PrintFile>> listFiles([String folder = '']) async {
    await _ensureBase();
    final storage = await _storagePath();
    // The MK3.9S takes ~1 s for 100 files; allow for a slow USB stick.
    final r = await _request('GET', '/api/v1/files/$storage/${_encode(folder)}${folder.isEmpty ? '' : '/'}',
        timeout: const Duration(seconds: 30));
    final listing = (jsonDecode(r.body) as Map).cast<String, Object?>();
    return filesFromPrusaListing(listing, folder, _base);
  }

  @override
  Future<PrintFile> fileDetails(PrintFile file) async => file;

  @override
  Future<void> startPrint(PrintFile file, {StartOptions? options}) async {
    await _ensureBase();
    final storage = await _storagePath();
    // 409 (printer busy) becomes a clear message in _request.
    await _request('POST', '/api/v1/files/$storage/${_encode(file.path)}', allow204: true);
  }

  @override
  Future<void> deleteFile(PrintFile file) async {
    if (file.isFolder) throw StateError('Folders can\'t be deleted from here');
    await _ensureBase();
    final storage = await _storagePath();
    try {
      await _request('DELETE', '/api/v1/files/$storage/${_encode(file.path)}',
          allow204: true, timeout: const Duration(seconds: 30));
    } on StateError catch (e) {
      // 409 "File is busy": being printed, or open on the printer's screen
      // (it shows a just-uploaded file until someone closes the preview).
      if (!e.message.contains('refused')) rethrow;
      throw StateError('The printer is using this file. If its screen shows the file, close it there, then try again.');
    }
  }

  static String _encode(String path) =>
      path.split('/').where((s) => s.isNotEmpty).map(Uri.encodeComponent).join('/');

  @override
  Future<List<CameraConfig>> discoverCameras() async => const [];

  @override
  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    _http.close();
    await _controller.close();
  }
}

class _AuthFailed implements Exception {
  const _AuthFailed(this.message);
  final String message;
}
