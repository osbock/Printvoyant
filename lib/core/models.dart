// User-configured things: printers and their cameras (spec §3).

enum CameraKind {
  mjpeg,
  snapshot,

  /// Bambu A1/P1: JPEG frames over TLS on port 6000.
  bambuJpeg,

  /// RTSP or RTSPS (Bambu X1/H2 on port 322, IP cameras).
  rtsp,

  /// Creality K2 series: WebRTC only, `http://<printer>:8000/call/webrtc_local`.
  crealityWebrtc,
}

class CameraConfig {
  const CameraConfig({
    required this.id,
    required this.name,
    required this.kind,
    required this.url,
    this.snapshotUrl,
    this.webrtcUrl,
    this.username,
    this.rotation = 0,
    this.flipHorizontal = false,
    this.flipVertical = false,
    this.startPaused = false,
    this.fromPrinter = false,
    this.secrets = const {},
    this.pinSha256,
    this.keepAwake,
  });

  final String id;
  final String name;
  final CameraKind kind;
  final Uri url;

  /// Still image for dashboard tiles, if the camera has one.
  final Uri? snapshotUrl;

  /// camera-streamer WebRTC endpoint (`/webcam/webrtc`). When set, live
  /// views use WebRTC (H.264, far less data) and fall back to [url].
  final Uri? webrtcUrl;

  /// Login name for user cameras that need one (RTSP). The password is a
  /// printer secret, `camera.<id>.password`, in secure storage.
  final String? username;

  String get passwordKey => 'camera.$id.password';
  final int rotation;
  final bool flipHorizontal;
  final bool flipVertical;
  final bool startPaused;

  /// Reported by the printer (e.g. Moonraker's webcam list) rather than
  /// added by the user.
  final bool fromPrinter;

  /// Login for cameras that need one (the Bambu access code). Only set on
  /// cameras a printer reports at runtime; never written to the file.
  final Map<String, String> secrets;

  /// SHA-256 of the camera's TLS certificate, for self-signed printers.
  final String? pinSha256;

  /// For cameras that sleep unless asked (the stock Snapmaker U1's
  /// monitor.jpg): call while the camera is watched, about once a minute.
  /// Set by the driver at runtime; never written to the file.
  final Future<void> Function()? keepAwake;

  CameraConfig withSecrets(Map<String, String> secrets) => CameraConfig(
        id: id,
        name: name,
        kind: kind,
        url: url,
        snapshotUrl: snapshotUrl,
        webrtcUrl: webrtcUrl,
        username: username,
        rotation: rotation,
        flipHorizontal: flipHorizontal,
        flipVertical: flipVertical,
        startPaused: startPaused,
        fromPrinter: fromPrinter,
        secrets: secrets,
        pinSha256: pinSha256,
        keepAwake: keepAwake,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'url': url.toString(),
        'snapshotUrl': snapshotUrl?.toString(),
        if (webrtcUrl != null) 'webrtcUrl': webrtcUrl.toString(),
        if (username != null && username!.isNotEmpty) 'username': username,
        'rotation': rotation,
        'flipHorizontal': flipHorizontal,
        'flipVertical': flipVertical,
        'startPaused': startPaused,
      };

  factory CameraConfig.fromJson(Map<String, Object?> j) => CameraConfig(
        id: j['id'] as String,
        name: j['name'] as String,
        kind: CameraKind.values.byName(j['kind'] as String),
        url: Uri.parse(j['url'] as String),
        snapshotUrl:
            j['snapshotUrl'] == null ? null : Uri.parse(j['snapshotUrl'] as String),
        webrtcUrl: j['webrtcUrl'] == null ? null : Uri.parse(j['webrtcUrl'] as String),
        username: j['username'] as String?,
        rotation: (j['rotation'] as num?)?.toInt() ?? 0,
        flipHorizontal: j['flipHorizontal'] as bool? ?? false,
        flipVertical: j['flipVertical'] as bool? ?? false,
        startPaused: j['startPaused'] as bool? ?? false,
      );
}

class PrinterConfig {
  const PrinterConfig({
    required this.id,
    required this.name,
    required this.driverId,
    this.settings = const {},
    this.secrets = const {},
    this.cameras = const [],
  });

  final String id;
  final String name;
  final String driverId;

  /// Non-secret settings from the driver's schema (host, port...).
  final Map<String, Object?> settings;

  /// Secret settings (API keys...). Kept in secure storage only.
  final Map<String, String> secrets;

  /// User-added cameras. Cameras the printer reports are discovered at
  /// connect time and not stored.
  final List<CameraConfig> cameras;

  String get host => (settings['host'] as String?)?.trim() ?? '';

  /// Ids of cameras the printer reports that the user chose not to show.
  Set<String> get hiddenCameras => {
        for (final id in (settings['hiddenCameras'] as List? ?? const [])) '$id',
      };

  /// Pause / resume / cancel are opt-in per printer (spec §8); off means
  /// monitor-only and the buttons are hidden.
  bool get controlsEnabled => settings['controls'] == true;

  PrinterConfig copyWith({
    String? name,
    Map<String, Object?>? settings,
    Map<String, String>? secrets,
    List<CameraConfig>? cameras,
  }) =>
      PrinterConfig(
        id: id,
        name: name ?? this.name,
        driverId: driverId,
        settings: settings ?? this.settings,
        secrets: secrets ?? this.secrets,
        cameras: cameras ?? this.cameras,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'driverId': driverId,
        'settings': settings,
        'cameras': [for (final c in cameras) c.toJson()],
      };

  factory PrinterConfig.fromJson(Map<String, Object?> j) => PrinterConfig(
        id: j['id'] as String,
        name: j['name'] as String,
        driverId: j['driverId'] as String,
        settings: Map<String, Object?>.from(j['settings'] as Map? ?? const {}),
        cameras: [
          for (final c in (j['cameras'] as List? ?? const []))
            CameraConfig.fromJson(Map<String, Object?>.from(c as Map)),
        ],
      );
}
