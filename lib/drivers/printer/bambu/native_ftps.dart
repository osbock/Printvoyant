import 'dart:io';

import 'package:flutter/services.dart';

import 'bambu_ftps.dart';

/// FTPS in native code, for servers that require TLS session reuse on data
/// connections (vsFTPd on the X1C, spec §6.3): BouncyCastle on Android
/// (android/…/NativeFtps.kt), OpenSSL on iOS and macOS (ios/Runner/FtpsSession.swift).
/// Each call is its own login.
class NativeFtps {
  const NativeFtps({required this.host, required this.accessCode, this.pin});

  final String host;
  final String accessCode;
  final String? pin;

  static const _channel = MethodChannel('printvoyant/ftps');

  static bool get available => Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  Map<String, Object?> get _args => {'host': host, 'code': accessCode, 'pin': pin};

  Future<List<FtpEntry>> list(String dir) async {
    final lines = await _call<List<Object?>>('list', {'dir': dir.isEmpty ? '/' : dir});
    return [for (final l in lines) ?FtpEntry.parse('$l')];
  }

  /// The front of [path]: [enough] decides, reading more each time.
  Future<Uint8List> read(String path, {required bool Function(Uint8List) enough}) async {
    for (final max in const [64 * 1024, 256 * 1024, 1024 * 1024]) {
      final bytes = await _call<Uint8List>('read', {'path': path, 'max': max});
      if (bytes.length < max || enough(bytes)) return bytes;
    }
    return _call<Uint8List>('read', {'path': path, 'max': 1024 * 1024});
  }

  Future<T> _call<T>(String method, Map<String, Object?> args) async {
    try {
      return (await _channel.invokeMethod<T>(method, {..._args, ...args}))!;
    } on PlatformException catch (e) {
      throw StateError(e.message ?? e.code);
    }
  }
}
