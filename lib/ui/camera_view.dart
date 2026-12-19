import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/camera_capture.dart';
import '../core/models.dart';
import '../core/tls_pin.dart';
import '../drivers/camera/camera_streamer_webrtc.dart';
import '../drivers/camera/frame_source.dart';
import '../drivers/camera/creality_webrtc.dart';
import '../drivers/camera/rtsp.dart';

enum CameraMode {
  /// Full video (WebRTC when the camera has it, else MJPEG), for the
  /// detail and full-screen views.
  live,

  /// Snapshot every few seconds, for dashboard cards: cheap on data.
  tile,
}

enum _Phase { paused, connecting, live, error }

final _isDesktop = Platform.isMacOS || Platform.isWindows || Platform.isLinux;

/// Whether cameras keep streaming in this app state. On a desktop a window
/// that loses focus is `inactive` but still on screen, so it keeps going
/// until it is hidden or minimized; on a phone `inactive` means something
/// covers the app (Control Center, a call), so it pauses.
@visibleForTesting
bool keepsStreaming(AppLifecycleState state, {required bool desktop}) =>
    state == AppLifecycleState.resumed || desktop && state == AppLifecycleState.inactive;

/// A camera with a play/pause button (spec §5, R10). Pausing closes the
/// connection and keeps the last frame, dimmed. It only streams while its
/// screen is the current one and the app is in the foreground.
class CameraView extends StatefulWidget {
  const CameraView({
    super.key,
    required this.camera,
    this.mode = CameraMode.live,
    this.onFullscreen,
    this.captureLabel,
    this.tileInterval = const Duration(seconds: 5),
    this.showOverlay = true,
  });

  final CameraConfig camera;
  final CameraMode mode;
  final VoidCallback? onFullscreen;

  /// The play/pause, status and full-screen strip over the picture. The TV
  /// wall draws its own status there instead.
  final bool showOverlay;

  /// When set, a camera button saves the picture to the photo gallery,
  /// named after this (the printer's name).
  final String? captureLabel;
  final Duration tileInterval;

  @override
  State<CameraView> createState() => _CameraViewState();
}

class _CameraViewState extends State<CameraView>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late bool _playing = !widget.camera.startPaused;
  bool _routeCurrent = true;
  bool _appResumed = true;

  _Phase _phase = _Phase.paused;
  String? _error;

  /// The full error, when there is more than the label shows: tap to see.
  String? _errorDetail;
  Uint8List? _frame;
  DateTime? _frameAt;

  /// Recent MJPEG frames (time, bytes), for the fps and data-rate label.
  final List<(DateTime, int)> _recent = [];

  // WebRTC (camera-streamer). Falls back to MJPEG if it can't connect.
  RTCVideoRenderer? _renderer;
  WebRtcCamera? _rtc;
  bool _usingRtc = false;
  bool _rtcFailed = false;
  Timer? _statsTimer;
  (DateTime, int)? _lastStats;
  double? _rtcMbps;

  // RTSP (libmpv through media_kit).
  Player? _player;
  VideoController? _video;
  bool _usingRtsp = false;
  bool _grabbing = false;

  http.Client? _client;
  StreamSubscription<Uint8List>? _sub;
  Timer? _timer;
  Timer? _wakeTimer;
  Timer? _ageTicker;
  int _generation = 0;

  bool get _shouldRun => _playing && _routeCurrent && _appResumed;

  // Saving a picture: the white flash fades out as this runs to 1.
  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 250),
    value: 1,
  );
  bool _capturing = false;

  /// Creality K2 cameras have nothing but WebRTC, so tiles use it too.
  bool get _isCreality => widget.camera.kind == CameraKind.crealityWebrtc;

  bool get _wantRtc =>
      _isCreality ||
      widget.mode == CameraMode.live &&
      widget.camera.webrtcUrl != null &&
      !_rtcFailed;

  bool get _isRtsp => widget.camera.kind == CameraKind.rtsp;

  /// Stills instead of video: snapshot cameras, and dashboard tiles of
  /// cameras that have a snapshot URL or are RTSP (one grabbed frame).
  bool get _snapshotMode =>
      widget.mode == CameraMode.tile &&
          (widget.camera.snapshotUrl != null || _isRtsp) ||
      widget.camera.kind == CameraKind.snapshot;

  /// An RTSP still means a new connection each time: poll less often. A
  /// snapshot camera watched on its own (not a tile) refreshes every 2 s,
  /// or 5 times a second if it is one that is kept awake (the stock U1
  /// writes about 5 frames a second then).
  Duration get _stillInterval =>
      widget.mode == CameraMode.live && widget.camera.kind == CameraKind.snapshot
      ? (widget.camera.keepAwake != null
            ? const Duration(milliseconds: 200)
            : const Duration(seconds: 2))
      : _isRtsp &&
          widget.camera.snapshotUrl == null &&
          widget.tileInterval < const Duration(seconds: 10)
      ? const Duration(seconds: 10)
      : widget.tileInterval;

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
    if (old.camera.url != widget.camera.url ||
        old.camera.webrtcUrl != widget.camera.webrtcUrl ||
        old.mode != widget.mode) {
      _stop();
      _rtcFailed = false;
      _sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = keepsStreaming(state, desktop: _isDesktop);
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ageTicker?.cancel();
    _flash.dispose();
    _stop();
    super.dispose();
  }

  /// The picture on screen at full resolution, as the camera sent it.
  Future<Uint8List?> _grabPicture() async {
    final stream = _renderer?.srcObject;
    if (_usingRtc && stream != null) {
      final tracks = stream.getVideoTracks();
      if (tracks.isNotEmpty) return (await tracks.first.captureFrame()).asUint8List();
    }
    final player = _player;
    if (_usingRtsp && player != null) return rtspScreenshot(player);
    return _frame;
  }

  /// Saves the picture to the gallery, with a flash (spec §5).
  Future<void> _capture() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    void say(String text) => messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    if (_capturing) return;
    if (_phase != _Phase.live) {
      say('Start the video to take a picture.');
      return;
    }
    setState(() => _capturing = true);
    try {
      final picture = await _grabPicture();
      if (picture == null || picture.isEmpty) throw StateError('No picture yet');
      unawaited(_flash.forward(from: 0));
      unawaited(HapticFeedback.mediumImpact());
      final jpeg = await compute(orientedJpeg, (picture, widget.camera));
      await Gal.putImageBytes(
        jpeg,
        // An album on iOS needs full access to the photo library; saving
        // only needs permission to add photos.
        album: Platform.isAndroid ? captureAlbum : null,
        name: captureName(widget.captureLabel ?? widget.camera.name, DateTime.now()),
      );
      say('Saved to Photos');
    } on GalException catch (e) {
      say(e.type == GalExceptionType.permissionDenied
          ? 'Printvoyant may not add photos. Allow it in Settings, then try again.'
          : 'Could not save the picture: ${e.type.message}');
    } catch (e) {
      say('Could not take a picture: ${'$e'.replaceFirst('Bad state: ', '')}');
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  void _sync() {
    final running =
        _sub != null ||
        _timer != null ||
        _rtc != null ||
        _player != null ||
        _phase == _Phase.connecting;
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
      _errorDetail = null;
    });
    if (_snapshotMode) {
      _wake();
      _pollSnapshot(gen);
      _timer = Timer.periodic(_stillInterval, (_) => _pollSnapshot(gen));
    } else if (_isRtsp) {
      _openRtsp(gen);
    } else if (_wantRtc) {
      _openRtc(gen);
    } else {
      _openStream(gen);
    }
  }

  /// Keeps a sleeping camera awake while it is watched; it sleeps again a
  /// few minutes after the last call.
  void _wake() {
    final keepAwake = widget.camera.keepAwake;
    if (keepAwake == null) return;
    unawaited(keepAwake());
    _wakeTimer = Timer.periodic(const Duration(seconds: 60), (_) => unawaited(keepAwake()));
  }

  void _stop() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _wakeTimer?.cancel();
    _wakeTimer = null;
    _sub?.cancel();
    _sub = null;
    _client?.close();
    _client = null;
    _recent.clear();
    _statsTimer?.cancel();
    _statsTimer = null;
    _lastStats = null;
    _rtcMbps = null;
    final rtc = _rtc;
    _rtc = null;
    if (rtc != null) unawaited(rtc.close());
    final player = _player;
    _player = null;
    if (player != null) {
      final wasLive = _usingRtsp;
      _usingRtsp = false;
      _video = null;
      unawaited(() async {
        // Keep the last picture while paused.
        if (wasLive) {
          try {
            final jpeg = await rtspScreenshot(player);
            if (jpeg != null && jpeg.isNotEmpty && mounted && !_usingRtsp) {
              setState(() {
                _frame = jpeg;
                _frameAt = DateTime.now();
              });
            }
          } catch (_) {}
        }
        await closeRtspPlayer(player);
      }());
    }
    if (_usingRtc) {
      _usingRtc = false;
      // WebRTC leaves no frame behind: show a still while paused.
      if (mounted) unawaited(_grabStill());
    }
    _disposeRenderer();
  }

  void _disposeRenderer() {
    final r = _renderer;
    _renderer = null;
    if (r == null) return;
    r.onResize = null;
    unawaited(() async {
      try {
        r.srcObject = null;
        await r.dispose();
      } catch (_) {}
    }());
  }

  Future<void> _grabStill() async {
    final url = widget.camera.snapshotUrl;
    if (url == null) return;
    final gen = _generation;
    try {
      final r = await http.get(url).timeout(const Duration(seconds: 8));
      if (r.statusCode == 200 && mounted && gen == _generation && !_usingRtc) {
        setState(() {
          _frame = r.bodyBytes;
          _frameAt = DateTime.now();
        });
      }
    } catch (_) {
      // Just a placeholder image.
    }
  }

  Future<void> _openRtc(int gen) async {
    final WebRtcCamera rtc = _rtc = _isCreality
        ? CrealityWebRtc(widget.camera.url)
        : CameraStreamerWebRtc(widget.camera.webrtcUrl!);
    try {
      // A fresh renderer per connection: a reused one keeps the old video
      // size while the new stream's texture starts over, and the picture
      // comes out stretched with black bars.
      _disposeRenderer();
      final renderer = _renderer = RTCVideoRenderer();
      await renderer.initialize();
      final stream = await rtc.connect();
      if (gen != _generation || !mounted) {
        unawaited(rtc.close());
        return;
      }
      renderer.srcObject = stream;
      renderer.onResize = () {
        if (mounted) setState(() {});
      };
      setState(() {
        _usingRtc = true;
        _phase = _Phase.live;
        _frameAt = DateTime.now();
      });
      _statsTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _sampleRtc(gen),
      );
      unawaited(rtc.failed.then((e) => _streamFailed(gen, e)));
    } catch (e) {
      if (gen != _generation || !mounted) return;
      if (_isCreality) {
        // Nothing to fall back to: show the error and try again.
        _rtc = null;
        unawaited(rtc.close());
        _streamFailed(gen, e);
        return;
      }
      // No WebRTC here (blocked, old camera-streamer…): use MJPEG from now on.
      _rtc = null;
      unawaited(rtc.close());
      _rtcFailed = true;
      _openStream(gen);
    }
  }

  Future<void> _sampleRtc(int gen) async {
    final bytes = await _rtc?.bytesReceived();
    if (bytes == null || gen != _generation || !mounted) return;
    final now = DateTime.now();
    final last = _lastStats;
    _lastStats = (now, bytes);
    if (last == null) return;
    final secs = now.difference(last.$1).inMilliseconds / 1000;
    if (secs <= 0) return;
    setState(() => _rtcMbps = (bytes - last.$2) * 8 / secs / 1e6);
  }

  Future<void> _pollSnapshot(int gen) async {
    if (_grabbing) return;
    _grabbing = true;
    try {
      final Uint8List bytes;
      var takenAt = DateTime.now();
      if (_isRtsp && widget.camera.snapshotUrl == null) {
        bytes = await grabRtspFrame(widget.camera);
      } else {
        final url = widget.camera.snapshotUrl ?? widget.camera.url;
        _client ??= http.Client();
        final r = await _client!
            .get(url, headers: const {'Cache-Control': 'no-cache'})
            .timeout(const Duration(seconds: 8));
        if (r.statusCode != 200) throw CameraHttpError('HTTP ${r.statusCode}');
        bytes = r.bodyBytes;
        // Caught while the printer rewrites it: keep the last frame.
        if (widget.camera.keepAwake != null && _frame != null && !_isWholeJpeg(bytes)) return;
        // A file that isn't refreshed (the stock U1's monitor.jpg when idle)
        // shows its real age: Date minus Last-Modified, both by the server's
        // clock, so the phone's clock doesn't matter.
        final age = stillAge(r.headers['date'], r.headers['last-modified']);
        if (age != null) takenAt = takenAt.subtract(age);
      }
      if (gen != _generation || !mounted) return;
      setState(() {
        _frame = bytes;
        _frameAt = takenAt;
        _phase = _Phase.live;
      });
    } catch (e) {
      debugPrint('camera ${widget.camera.name}: still failed: ${redactLogin('$e')}');
      if (gen != _generation || !mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = _describe(e);
        _errorDetail = _detailOf(e);
      });
    } finally {
      _grabbing = false;
    }
  }

  Future<void> _openRtsp(int gen) async {
    try {
      final player = await openRtspPlayer(widget.camera);
      if (gen != _generation || !mounted) {
        unawaited(closeRtspPlayer(player));
        return;
      }
      _player = player;
      final video = VideoController(player);
      setState(() => _video = video);
      // libmpv reports recoverable problems here too (a hardware decoder
      // that won't start before it falls back to software), so errors are
      // kept for the message; the stream fails when no picture comes.
      String? lastError;
      player.stream.error.listen((e) => lastError = e);
      player.stream.completed.listen((done) {
        if (done) _streamFailed(gen, 'Stream ended');
      });
      await player.open(Media(rtspPlayUrl(widget.camera).toString()));
      try {
        await video.waitUntilFirstFrameRendered.timeout(const Duration(seconds: 15));
      } on TimeoutException {
        throw await rtspFailure(widget.camera, lastError);
      }
      if (gen != _generation || !mounted) return;
      setState(() {
        _usingRtsp = true;
        _phase = _Phase.live;
        _frameAt = DateTime.now();
      });
      _statsTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
        final p = _player;
        if (p == null) return;
        final mbps = await rtspMbps(p);
        if (mounted && gen == _generation) setState(() => _rtcMbps = mbps);
      });
    } catch (e) {
      _streamFailed(gen, e);
    }
  }

  void _openStream(int gen) {
    _sub = openFrames(widget.camera).listen(
      (frame) {
        if (!mounted || gen != _generation) return;
        final now = DateTime.now();
        _recent
          ..add((now, frame.length))
          ..removeWhere(
            (t) => now.difference(t.$1) > const Duration(seconds: 2),
          );
        setState(() {
          _frame = frame;
          _frameAt = now;
          _phase = _Phase.live;
        });
      },
      onError: (Object e) => _streamFailed(gen, e),
      onDone: () => _streamFailed(gen, 'Stream ended'),
      cancelOnError: true,
    );
  }

  void _streamFailed(int gen, Object e) {
    if (gen != _generation || !mounted) return;
    _stop();
    setState(() {
      _phase = _Phase.error;
      _error = _describe(e);
      _errorDetail = _detailOf(e);
    });
    // Retry while the user still wants video.
    final retryGen = _generation;
    _timer = Timer(const Duration(seconds: 4), () {
      _timer = null;
      if (retryGen == _generation && _shouldRun && mounted) _start();
    });
  }

  String? _detailOf(Object e) {
    final full = e is CameraHttpError ? e.detail ?? e.message : redactLogin('$e');
    return full.trim() == _describe(e).trim() ? null : full;
  }

  void _showErrorDetail() {
    final detail = _errorDetail;
    if (detail == null) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_error ?? 'Camera error'),
        content: SingleChildScrollView(
          child: SelectableText(
            detail,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: '${_error ?? ''}\n\n$detail'));
              ScaffoldMessenger.maybeOf(context)
                  ?.showSnackBar(const SnackBar(content: Text('Copied')));
            },
            child: const Text('Copy'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  String _describe(Object e) => switch (e) {
    TimeoutException() => 'No answer from camera',
    CertificateChanged() => 'Camera certificate changed',
    RtspError(:final message) => _rtspMessage(redactLogin(message)),
    CameraHttpError(:final message) => message,
    _ => e.toString().split('\n').first,
  };

  static String _rtspMessage(String m) {
    final l = m.toLowerCase();
    if (l.startsWith('camera ')) return m; // already explained (rtspFailure)
    if (l.contains('401') || l.contains('unauthorized')) {
      return 'Camera login refused';
    }
    if (l.contains('refused') || l.contains('failed to open')) {
      return 'Camera did not answer';
    }
    return m.split('\n').first;
  }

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
        if (_usingRtc) {
          // The resolution shows when the camera changes mode mid-stream.
          final h = _renderer?.videoHeight ?? 0;
          final res = h > 0 ? ' · ${h}p' : '';
          return _rtcMbps == null ? 'WebRTC$res' : 'WebRTC$res · ${_rate(_rtcMbps!)}';
        }
        if (_usingRtsp) {
          return _rtcMbps == null ? 'RTSP' : 'RTSP · ${_rate(_rtcMbps!)}';
        }
        final fps = _recent.length / 2;
        final mbps = _recent.fold<int>(0, (a, f) => a + f.$2) * 8 / 2 / 1e6;
        return fps >= 1
            ? 'Live · ${fps.toStringAsFixed(0)} fps · ${_rate(mbps)}'
            : 'Live · ${_age()}';
    }
  }

  static String _rate(double mbps) => mbps >= 1
      ? '${mbps.toStringAsFixed(1)} Mbit/s'
      : '${(mbps * 1000).toStringAsFixed(0)} kbit/s';

  String _age() {
    if (_frameAt == null) return '';
    return ageLabel(DateTime.now().difference(_frameAt!));
  }

  @override
  Widget build(BuildContext context) {
    final cam = widget.camera;
    final frame = _frame;
    Widget image = _video != null && (_usingRtsp || frame == null)
        ? Video(
            controller: _video!,
            controls: null,
            fill: Colors.black,
            wakelock: false,
            pauseUponEnteringBackgroundMode: false,
            resumeUponEnteringForegroundMode: false,
          )
        : _usingRtc && _renderer != null
        ? RTCVideoView(
            _renderer!,
            objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
          )
        : frame == null
        ? const SizedBox.expand()
        : Image.memory(frame, gaplessPlayback: true, fit: BoxFit.contain);
    if (cam.flipHorizontal || cam.flipVertical) {
      image = Transform.flip(
        flipX: cam.flipHorizontal,
        flipY: cam.flipVertical,
        child: image,
      );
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
          if (frame == null &&
              !_usingRtc &&
              !_usingRtsp &&
              _phase != _Phase.connecting)
            Center(
              child: Icon(
                _phase == _Phase.error
                    ? Icons.videocam_off_outlined
                    : Icons.videocam_outlined,
                color: Colors.white54,
                size: small ? 32 : 48,
              ),
            ),
          if (_phase == _Phase.connecting)
            const Center(
              child: CircularProgressIndicator(color: Colors.white70),
            ),
          if (!_playing && !small)
            Center(
              child: IconButton.filledTonal(
                iconSize: 40,
                onPressed: _toggle,
                icon: const Icon(Icons.play_arrow_rounded),
                tooltip: 'Start video',
              ),
            ),
          // Without the strip, still say why there is no picture.
          if (!widget.showOverlay && _phase == _Phase.error)
            Positioned(
              left: 8,
              top: 8,
              right: 8,
              child: Align(
                alignment: Alignment.topLeft,
                child: _OverlayLabel(_label(), small: small),
              ),
            ),
          if (widget.showOverlay)
          Positioned(
            left: 4,
            bottom: 4,
            right: 4,
            child: Row(
              children: [
                _OverlayButton(
                  icon: _playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  tooltip: _playing ? 'Pause video' : 'Start video',
                  onPressed: _toggle,
                  small: small,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _phase == _Phase.error && _errorDetail != null
                        ? GestureDetector(
                            onTap: _showErrorDetail,
                            child: _OverlayLabel(_label(), small: small, more: true),
                          )
                        : _OverlayLabel(_label(), small: small),
                  ),
                ),
                if (widget.captureLabel != null && !small) ...[
                  _OverlayButton(
                    icon: Icons.photo_camera_outlined,
                    tooltip: 'Save picture to Photos',
                    onPressed: _capture,
                  ),
                  const SizedBox(width: 6),
                ],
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
          if (widget.captureLabel != null)
            IgnorePointer(
              child: FadeTransition(
                opacity: ReverseAnimation(_flash),
                child: const ColoredBox(color: Colors.white),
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
  const _OverlayLabel(this.text, {this.small = false, this.more = false});
  final String text;
  final bool small;

  /// Tapping shows more: draws an info mark.
  final bool more;

  @override
  Widget build(BuildContext context) => text.isEmpty
      ? const SizedBox.shrink()
      : DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white, fontSize: small ? 11 : 13),
                  ),
                ),
                if (more) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.info_outline, color: Colors.white, size: small ? 12 : 14),
                ],
              ],
            ),
          ),
        );
}

/// Full-screen camera with pinch-zoom; any orientation.
class CameraFullscreenPage extends StatefulWidget {
  const CameraFullscreenPage({super.key, required this.camera, this.captureLabel});
  final CameraConfig camera;

  /// See [CameraView.captureLabel].
  final String? captureLabel;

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
          child: CameraView(camera: widget.camera, captureLabel: widget.captureLabel),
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

/// How old a served still is, from its `Date` and `Last-Modified` headers;
/// null when either is missing or the file is newer than a few seconds.
Duration? stillAge(String? date, String? lastModified) {
  if (date == null || lastModified == null) return null;
  try {
    final age = HttpDate.parse(date).difference(HttpDate.parse(lastModified));
    return age > const Duration(seconds: 3) ? age : null;
  } on HttpException {
    return null; // HttpDate.parse's error for an unreadable date
  }
}

String ageLabel(Duration d) {
  if (d.inSeconds < 2) return 'just now';
  if (d.inSeconds < 60) return '${d.inSeconds}s ago';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

/// A JPEG that ends with its end-of-image marker (FF D9).
bool _isWholeJpeg(Uint8List b) =>
    b.length > 4 && b[b.length - 2] == 0xFF && b[b.length - 1] == 0xD9;
