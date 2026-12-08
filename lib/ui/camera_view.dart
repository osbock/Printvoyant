import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../drivers/camera/mjpeg_parser.dart';

enum CameraMode {
  /// Full video (MJPEG), for the detail and full-screen views.
  live,

  /// Snapshot every few seconds, for dashboard cards: cheap on data.
  tile,
}

enum _Phase { paused, connecting, live, error }

/// A camera with a play/pause button (spec §5, R10). Pausing closes the
/// connection and keeps the last frame, dimmed. It only streams while its
/// screen is the current one and the app is in the foreground.
class CameraView extends StatefulWidget {
  const CameraView({
    super.key,
    required this.camera,
    this.mode = CameraMode.live,
    this.onFullscreen,
    this.tileInterval = const Duration(seconds: 5),
  });

  final CameraConfig camera;
  final CameraMode mode;
  final VoidCallback? onFullscreen;
  final Duration tileInterval;

  @override
  State<CameraView> createState() => _CameraViewState();
}

class _CameraViewState extends State<CameraView> with WidgetsBindingObserver {
  late bool _playing = !widget.camera.startPaused;
  bool _routeCurrent = true;
  bool _appResumed = true;

  _Phase _phase = _Phase.paused;
  String? _error;
  Uint8List? _frame;
  DateTime? _frameAt;
  final List<DateTime> _recent = [];

  http.Client? _client;
  StreamSubscription<List<int>>? _sub;
  Timer? _timer;
  Timer? _ageTicker;
  int _generation = 0;

  bool get _shouldRun => _playing && _routeCurrent && _appResumed;

  bool get _snapshotMode =>
      widget.mode == CameraMode.tile && widget.camera.snapshotUrl != null ||
      widget.camera.kind == CameraKind.snapshot;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ageTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _frameAt != null && _phase != _Phase.live) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _sync();
  }

  @override
  void didUpdateWidget(CameraView old) {
    super.didUpdateWidget(old);
    if (old.camera.url != widget.camera.url || old.mode != widget.mode) {
      _stop();
      _sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ageTicker?.cancel();
    _stop();
    super.dispose();
  }

  void _sync() {
    final running = _sub != null || _timer != null || _phase == _Phase.connecting;
    if (_shouldRun && !running) _start();
    if (!_shouldRun && running) _stop();
    if (!_shouldRun && _phase != _Phase.paused && mounted) {
      setState(() => _phase = _Phase.paused);
    }
  }

  void _start() {
    final gen = ++_generation;
    setState(() {
      _phase = _Phase.connecting;
      _error = null;
    });
    if (_snapshotMode) {
      _pollSnapshot(gen);
      _timer = Timer.periodic(widget.tileInterval, (_) => _pollSnapshot(gen));
    } else {
      _openStream(gen);
    }
  }

  void _stop() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _sub?.cancel();
    _sub = null;
    _client?.close();
    _client = null;
    _recent.clear();
  }

  Future<void> _pollSnapshot(int gen) async {
    final url = widget.camera.snapshotUrl ?? widget.camera.url;
    _client ??= http.Client();
    try {
      final r = await _client!
          .get(url, headers: const {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 8));
      if (gen != _generation || !mounted) return;
      if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
      setState(() {
        _frame = r.bodyBytes;
        _frameAt = DateTime.now();
        _phase = _Phase.live;
      });
    } catch (e) {
      if (gen != _generation || !mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = _describe(e);
      });
    }
  }

  Future<void> _openStream(int gen) async {
    final client = _client = http.Client();
    try {
      final resp = await client
          .send(http.Request('GET', widget.camera.url))
          .timeout(const Duration(seconds: 8));
      if (gen != _generation) return;
      if (resp.statusCode != 200) throw HttpException('HTTP ${resp.statusCode}');
      final parser = MjpegFrameParser();
      _sub = resp.stream.listen(
        (chunk) {
          final frames = parser.add(chunk);
          if (frames.isEmpty || !mounted || gen != _generation) return;
          final now = DateTime.now();
          _recent
            ..add(now)
            ..removeWhere((t) => now.difference(t) > const Duration(seconds: 2));
          setState(() {
            _frame = frames.last;
            _frameAt = now;
            _phase = _Phase.live;
          });
        },
        onError: (Object e) => _streamFailed(gen, e),
        onDone: () => _streamFailed(gen, 'Stream ended'),
        cancelOnError: true,
      );
    } catch (e) {
      _streamFailed(gen, e);
    }
  }

  void _streamFailed(int gen, Object e) {
    if (gen != _generation || !mounted) return;
    _stop();
    setState(() {
      _phase = _Phase.error;
      _error = _describe(e);
    });
    // Retry while the user still wants video.
    final retryGen = _generation;
    _timer = Timer(const Duration(seconds: 4), () {
      _timer = null;
      if (retryGen == _generation && _shouldRun && mounted) _start();
    });
  }

  String _describe(Object e) => switch (e) {
        TimeoutException() => 'No answer from camera',
        HttpException(:final message) => message,
        _ => e.toString().split('\n').first,
      };

  void _toggle() {
    setState(() => _playing = !_playing);
    _sync();
  }

  String _label() {
    switch (_phase) {
      case _Phase.paused:
        return 'Paused';
      case _Phase.connecting:
        return 'Connecting…';
      case _Phase.error:
        return _error ?? 'No signal';
      case _Phase.live:
        if (_snapshotMode) return _age();
        final fps = _recent.length / 2;
        return fps >= 1 ? 'Live · ${fps.toStringAsFixed(0)} fps' : 'Live · ${_age()}';
    }
  }

  String _age() {
    if (_frameAt == null) return '';
    final s = DateTime.now().difference(_frameAt!).inSeconds;
    return s < 2 ? 'just now' : '${s}s ago';
  }

  @override
  Widget build(BuildContext context) {
    final cam = widget.camera;
    final frame = _frame;
    Widget image = frame == null
        ? const SizedBox.expand()
        : Image.memory(frame, gaplessPlayback: true, fit: BoxFit.contain);
    if (cam.flipHorizontal || cam.flipVertical) {
      image = Transform.flip(flipX: cam.flipHorizontal, flipY: cam.flipVertical, child: image);
    }
    if (cam.rotation % 360 != 0) {
      image = RotatedBox(quarterTurns: (cam.rotation ~/ 90) % 4, child: image);
    }
    final dim = _phase != _Phase.live;
    final small = widget.mode == CameraMode.tile;

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedOpacity(
            opacity: dim && frame != null ? 0.45 : 1,
            duration: const Duration(milliseconds: 200),
            child: image,
          ),
          if (frame == null && _phase != _Phase.connecting)
            Center(
              child: Icon(
                _phase == _Phase.error ? Icons.videocam_off_outlined : Icons.videocam_outlined,
                color: Colors.white54,
                size: small ? 32 : 48,
              ),
            ),
          if (_phase == _Phase.connecting)
            const Center(child: CircularProgressIndicator(color: Colors.white70)),
          if (!_playing && !small)
            Center(
              child: IconButton.filledTonal(
                iconSize: 40,
                onPressed: _toggle,
                icon: const Icon(Icons.play_arrow_rounded),
                tooltip: 'Start video',
              ),
            ),
          Positioned(
            left: 4,
            bottom: 4,
            right: 4,
            child: Row(
              children: [
                _OverlayButton(
                  icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  tooltip: _playing ? 'Pause video' : 'Start video',
                  onPressed: _toggle,
                  small: small,
                ),
                const SizedBox(width: 6),
                Flexible(child: _OverlayLabel(_label(), small: small)),
                const Spacer(),
                if (widget.onFullscreen != null)
                  _OverlayButton(
                    icon: Icons.fullscreen_rounded,
                    tooltip: 'Full screen',
                    onPressed: widget.onFullscreen!,
                    small: small,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OverlayButton extends StatelessWidget {
  const _OverlayButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.small = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool small;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black54,
        shape: const CircleBorder(),
        child: IconButton(
          visualDensity: small ? VisualDensity.compact : VisualDensity.standard,
          iconSize: small ? 18 : 24,
          color: Colors.white,
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon),
        ),
      );
}

class _OverlayLabel extends StatelessWidget {
  const _OverlayLabel(this.text, {this.small = false});
  final String text;
  final bool small;

  @override
  Widget build(BuildContext context) => text.isEmpty
      ? const SizedBox.shrink()
      : DecoratedBox(
          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.white, fontSize: small ? 11 : 13),
            ),
          ),
        );
}

/// Full-screen camera with pinch-zoom; any orientation.
class CameraFullscreenPage extends StatefulWidget {
  const CameraFullscreenPage({super.key, required this.camera});
  final CameraConfig camera;

  @override
  State<CameraFullscreenPage> createState() => _CameraFullscreenPageState();
}

class _CameraFullscreenPageState extends State<CameraFullscreenPage> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            InteractiveViewer(
              maxScale: 5,
              child: CameraView(camera: widget.camera),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: _OverlayButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ],
        ),
      );
}

class HttpException implements Exception {
  const HttpException(this.message);
  final String message;
  @override
  String toString() => message;
}
