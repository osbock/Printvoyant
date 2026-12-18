// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

/// Sending printers from a phone to the Android TV app over the LAN
/// (spec §6.5).
///
/// The TV makes a one-time X25519 key and shows its address and a code: the
/// first 50 bits of SHA-256 of that public key. The phone fetches the key,
/// checks it against the code (so it only talks to that TV), makes its own
/// one-time key and sends the printers, secrets included, sealed with
/// AES-256-GCM under a key derived from the X25519 shared secret. Someone
/// listening on the network sees only ciphertext; someone posing as the TV
/// would need a key whose hash matches the code. The TV shows what came in
/// and adds it only when the person at the TV accepts.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

import 'models.dart';

/// The port the TV listens on, when it is free.
const tvPairPort = 47630;

const _info = 'printvoyant-pair-v1';

/// Code letters: no 0/O, 1/I/L or U, so it reads aloud and types cleanly.
const _alphabet = '23456789ABCDEFGHJKMNPQRSTVWXYZ';

/// The code for a TV public key, as `XXXXX-XXXXX`.
String pairCodeFor(List<int> publicKey) {
  final digest = hash.sha256.convert(publicKey).bytes;
  // 10 symbols from a 30-letter alphabet: ~49 bits.
  var n = BigInt.zero;
  for (final b in digest.take(8)) {
    n = (n << 8) | BigInt.from(b);
  }
  final base = BigInt.from(_alphabet.length);
  final out = StringBuffer();
  for (var i = 0; i < 10; i++) {
    if (i == 5) out.write('-');
    out.write(_alphabet[(n % base).toInt()]);
    n ~/= base;
  }
  return out.toString();
}

/// The code as typed: upper case, without spaces or dashes.
String normalizePairCode(String code) =>
    code.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');

/// The link a TV shows as a QR code; the phone app opens it (see [PairLink]).
/// Flutter routes it as `/pair?h=…&c=…` (lib/main.dart).
Uri pairLink(String host, int port, String code) => Uri(
  scheme: 'printvoyant',
  host: 'tv',
  path: '/pair',
  queryParameters: {'h': '$host:$port', 'c': code},
);

/// A scanned or typed pairing link.
class PairLink {
  const PairLink(this.address, this.code);
  final String address;
  final String code;

  /// Reads the link, or the route Flutter makes of it (`/pair?…`).
  static PairLink? tryParse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.path != '/pair') return null;
    final h = uri.queryParameters['h'];
    final c = uri.queryParameters['c'];
    if (h == null || c == null) return null;
    return PairLink(h, c);
  }
}

AesGcm get _aead => AesGcm.with256bits();

Future<SecretKey> _sessionKey(
  SimpleKeyPair mine,
  SimplePublicKey theirs,
  List<int> tvPub,
  List<int> phonePub,
) async {
  final shared = await X25519().sharedSecretKey(keyPair: mine, remotePublicKey: theirs);
  return Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
    secretKey: shared,
    nonce: [...tvPub, ...phonePub],
    info: utf8.encode(_info),
  );
}

Map<String, Object?> _printerJson(PrinterConfig p) => {...p.toJson(), 'secrets': p.secrets};

PrinterConfig _printerFrom(Map<String, Object?> j) => PrinterConfig.fromJson(j).copyWith(
  secrets: Map<String, String>.from(j['secrets'] as Map? ?? const {}),
);

class PairException implements Exception {
  PairException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Phone side: sends [printers] to the TV at [address] (`host` or
/// `host:port`) whose screen shows [code]. Returns how many it added;
/// throws [PairException] when the code is wrong or the TV declines.
Future<int> sendPrintersToTv({
  required String address,
  required String code,
  required List<PrinterConfig> printers,
  HttpClient? client,
}) async {
  final a = address.trim();
  final colon = a.lastIndexOf(':');
  final host = colon > 0 && !a.endsWith(']') ? a.substring(0, colon) : a;
  final port = colon > 0 ? int.tryParse(a.substring(colon + 1)) ?? tvPairPort : tvPairPort;
  final http = client ?? HttpClient();
  http.connectionTimeout = const Duration(seconds: 6);
  try {
    Future<Map<String, Object?>> call(String method, String path, [Object? body]) async {
      final req = await http.openUrl(method, Uri(scheme: 'http', host: host, port: port, path: path));
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      final json = text.isEmpty ? <String, Object?>{} : jsonDecode(text) as Map<String, Object?>;
      if (res.statusCode != 200) {
        throw PairException(json['error'] as String? ?? 'The TV answered ${res.statusCode}.');
      }
      return json;
    }

    final hello = await call('GET', '/pair/v1/key');
    final tvPub = base64Url.decode(hello['pub'] as String);
    if (normalizePairCode(pairCodeFor(tvPub)) != normalizePairCode(code)) {
      throw PairException(
        'That code doesn\'t match the TV at $host. Check the code on the TV screen, '
        'or open the pairing screen again if it has changed.',
      );
    }
    final mine = await X25519().newKeyPair();
    final phonePub = (await mine.extractPublicKey()).bytes;
    final key = await _sessionKey(mine, SimplePublicKey(tvPub, type: KeyPairType.x25519), tvPub, phonePub);
    final box = await _aead.encrypt(
      utf8.encode(jsonEncode({'v': 1, 'printers': [for (final p in printers) _printerJson(p)]})),
      secretKey: key,
      aad: utf8.encode(_info),
    );
    final done = await call('POST', '/pair/v1/send', {
      'pub': base64Url.encode(phonePub),
      'nonce': base64Url.encode(box.nonce),
      'data': base64Url.encode(box.cipherText),
      'mac': base64Url.encode(box.mac.bytes),
    });
    return (done['added'] as num?)?.toInt() ?? printers.length;
  } on SocketException catch (e) {
    throw PairException(
      'Could not reach the TV at $host:$port (${e.osError?.message ?? e.message}). '
      'Is the pairing screen open, and are both on the same network?',
    );
  } on TimeoutException {
    throw PairException('The TV at $host:$port did not answer.');
  } finally {
    if (client == null) http.close(force: true);
  }
}

/// TV side: listens for one phone while the pairing screen is open.
class TvPairServer {
  TvPairServer._(this._server, this._keyPair, this.publicKey, this.onReceived);

  final HttpServer _server;
  final SimpleKeyPair _keyPair;
  final List<int> publicKey;

  /// Asks the person at the TV whether to add these; true adds them.
  final Future<bool> Function(List<PrinterConfig> printers) onReceived;

  bool _busy = false;

  int get port => _server.port;
  String get code => pairCodeFor(publicKey);

  /// [port] 0 picks a free one (tests).
  static Future<TvPairServer> start({
    required Future<bool> Function(List<PrinterConfig>) onReceived,
    int port = tvPairPort,
  }) async {
    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } on SocketException {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    final kp = await X25519().newKeyPair();
    final pub = (await kp.extractPublicKey()).bytes;
    final s = TvPairServer._(server, kp, pub, onReceived);
    server.listen(s._handle);
    return s;
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    Future<void> reply(int status, Map<String, Object?> body) async {
      res.statusCode = status;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(body));
      await res.close();
    }

    try {
      if (req.method == 'GET' && req.uri.path == '/pair/v1/key') {
        return await reply(200, {'pub': base64Url.encode(publicKey)});
      }
      if (req.method != 'POST' || req.uri.path != '/pair/v1/send') {
        return await reply(404, {'error': 'Not found'});
      }
      if (_busy) return await reply(409, {'error': 'The TV is already asking about other printers.'});
      final bytes = <int>[];
      await for (final chunk in req) {
        bytes.addAll(chunk);
        if (bytes.length > 1 << 20) return await reply(413, {'error': 'Too much data'});
      }
      final body = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
      final phonePub = base64Url.decode(body['pub'] as String);
      final key = await _sessionKey(
        _keyPair,
        SimplePublicKey(phonePub, type: KeyPairType.x25519),
        publicKey,
        phonePub,
      );
      final List<int> clear;
      try {
        clear = await _aead.decrypt(
          SecretBox(
            base64Url.decode(body['data'] as String),
            nonce: base64Url.decode(body['nonce'] as String),
            mac: Mac(base64Url.decode(body['mac'] as String)),
          ),
          secretKey: key,
          aad: utf8.encode(_info),
        );
      } on SecretBoxAuthenticationError {
        return await reply(403, {'error': 'Could not read what the phone sent.'});
      }
      final payload = jsonDecode(utf8.decode(clear)) as Map<String, Object?>;
      final printers = [
        for (final p in (payload['printers'] as List? ?? const []))
          _printerFrom(Map<String, Object?>.from(p as Map)),
      ];
      if (printers.isEmpty) return await reply(400, {'error': 'No printers were sent.'});
      _busy = true;
      try {
        final ok = await onReceived(printers);
        return ok
            ? await reply(200, {'added': printers.length})
            : await reply(403, {'error': 'Declined on the TV.'});
      } finally {
        _busy = false;
      }
    } catch (e) {
      try {
        await reply(400, {'error': 'Bad request'});
      } catch (_) {}
    }
  }
}

/// This device's LAN IPv4 addresses, for the TV to show.
Future<List<String>> localAddresses() async {
  final out = <String>[];
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    for (final a in i.addresses) {
      if (!a.isLoopback && !a.isLinkLocal) out.add(a.address);
    }
  }
  return out;
}
