import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// HTTP Digest authentication (RFC 2617/7616, MD5), as PrusaLink offers it.
class DigestAuth {
  DigestAuth(this.user, this.password, {String Function()? cnonce})
      : _cnonce = cnonce ?? _randomCnonce;

  final String user;
  final String password;
  final String Function() _cnonce;
  Map<String, String>? _challenge;
  int _nc = 0;

  bool get hasChallenge => _challenge != null;

  /// Stores the server's `WWW-Authenticate: Digest ...` challenge.
  /// Returns false if the header isn't a Digest challenge.
  bool readChallenge(String? header) {
    if (header == null || !header.trimLeft().toLowerCase().startsWith('digest')) return false;
    final params = <String, String>{};
    final rx = RegExp(r'(\w+)=(?:"([^"]*)"|([^,\s]*))');
    for (final m in rx.allMatches(header.substring(header.toLowerCase().indexOf('digest') + 6))) {
      params[m.group(1)!.toLowerCase()] = m.group(2) ?? m.group(3) ?? '';
    }
    if (!params.containsKey('nonce')) return false;
    _challenge = params;
    _nc = 0;
    return true;
  }

  /// The Authorization header for [method] and [uri] (path and query).
  String header(String method, String uri) {
    final c = _challenge!;
    final realm = c['realm'] ?? '';
    final nonce = c['nonce']!;
    final qop = (c['qop'] ?? '').split(',').map((s) => s.trim()).contains('auth') ? 'auth' : null;
    final ha1 = _md5('$user:$realm:$password');
    final ha2 = _md5('$method:$uri');
    final parts = <String>[
      'username="$user"',
      'realm="$realm"',
      'nonce="$nonce"',
      'uri="$uri"',
    ];
    String response;
    if (qop != null) {
      _nc++;
      final nc = _nc.toRadixString(16).padLeft(8, '0');
      final cnonce = _cnonce();
      response = _md5('$ha1:$nonce:$nc:$cnonce:$qop:$ha2');
      parts.addAll(['qop=$qop', 'nc=$nc', 'cnonce="$cnonce"']);
    } else {
      response = _md5('$ha1:$nonce:$ha2');
    }
    parts.add('response="$response"');
    if (c['opaque'] != null) parts.add('opaque="${c['opaque']}"');
    parts.add('algorithm=MD5');
    return 'Digest ${parts.join(', ')}';
  }

  static String _md5(String s) => md5.convert(utf8.encode(s)).toString();

  static String _randomCnonce() {
    final r = Random.secure();
    return List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }
}
