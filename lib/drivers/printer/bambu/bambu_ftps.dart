import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../core/tls_pin.dart';

/// Just enough FTPS for a Bambu printer's SD card (spec §6.3): implicit TLS
/// on port 990, user `bblp` + access code, passive mode, protected data
/// connections. The certificate is the same as MQTT's, so the same pin.
///
/// Bambu's server (BBL-P003) answers LIST in Unix `ls -l` form and has no
/// MLSD. The X1C supports REST (resume from an offset); the A1 mini does
/// not, so partial reads always start at the beginning and stop early.
class BambuFtps {
  BambuFtps._(this._host, this._pin, this._socket, this._log) {
    _lines = StreamIterator(
      _socket.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()),
    );
  }

  final String _host;
  final String? _pin;
  final SecureSocket _socket;
  final void Function(String)? _log;
  late final StreamIterator<String> _lines;

  /// One command at a time on the control connection.
  Future<void> _lock = Future.value();

  static const port = 990;

  /// The server's 220 line ("BBL-P003 FTP Server", "(vsFTPd 3.0.3)").
  String greeting = '';

  /// vsFTPd (X1C) wants TLS session reuse on data connections, which
  /// Dart can't do: use NativeFtps (Android, iOS) for transfers.
  bool get needsSessionReuse => greeting.contains('vsFTPd');

  bool _closed = false;

  /// False once the connection was closed or a read was stopped early;
  /// connect again for more.
  bool get isOpen => !_closed;

  static Future<BambuFtps> connect(
    String host, {
    required String accessCode,
    String? pin,
    Duration timeout = const Duration(seconds: 10),
    void Function(String)? log,
  }) async {
    // The timeout covers the TLS handshake too, which can stall when the
    // printer is still closing a previous session.
    final socket = await SecureSocket.connect(
      host,
      port,
      timeout: timeout,
      onBadCertificate: pinChecker(pin, (_) {}),
    ).timeout(timeout + const Duration(seconds: 5));
    final ftp = BambuFtps._(host, pin, socket, log);
    try {
      ftp.greeting = (await ftp._expect(null, {220})).text;
      final user = await ftp._command('USER bblp');
      if (user.code != 331 && user.code != 230) throw FtpError(user);
      if (user.code == 331) {
        final pass = await ftp._command('PASS $accessCode');
        if (pass.code == 530) throw const FtpLoginFailed();
        if (pass.code != 230) throw FtpError(pass);
      }
      await ftp._expect('PBSZ 0', {200});
      await ftp._expect('PROT P', {200});
      await ftp._expect('TYPE I', {200});
      return ftp;
    } catch (_) {
      socket.destroy();
      rethrow;
    }
  }

  /// Entries in [dir] ('' or '/' for the top).
  Future<List<FtpEntry>> list(String dir) => _serial(() async {
        final path = dir.isEmpty ? '/' : (dir.startsWith('/') ? dir : '/$dir');
        final data = await _transfer('LIST $path');
        final bytes = await _readAll(data);
        await _expect(null, {226, 250});
        return [
          for (final line in const LineSplitter().convert(utf8.decode(bytes, allowMalformed: true)))
            ?FtpEntry.parse(line),
        ];
      });

  /// Reads [path] from the start. [enough] sees the bytes so far after each
  /// chunk; when it returns true the transfer is stopped there (the server
  /// has no REST on some models, so this is how only the front is read).
  Future<Uint8List> read(String path, {bool Function(Uint8List soFar)? enough}) => _serial(() async {
        final data = await _transfer('RETR ${path.startsWith('/') ? path : '/$path'}');
        final buf = BytesBuilder(copy: false);
        var stopped = false;
        await for (final chunk in data) {
          buf.add(chunk);
          if (enough != null && enough(buf.toBytes())) {
            stopped = true;
            break; // cancels the subscription
          }
        }
        data.destroy();
        if (stopped) {
          // The A1 mini drops the control connection when a transfer is cut
          // short, so don't count on it: this session is done.
          _closed = true;
          _socket.destroy();
          return buf.takeBytes();
        }
        await _expect(null, {226, 250});
        return buf.takeBytes();
      });

  /// Deletes the file at [path].
  Future<void> delete(String path) => _serial(() async {
        final r = await _command('DELE ${path.startsWith('/') ? path : '/$path'}');
        if (r.code != 250) throw FtpError(r);
      });

  Future<void> close() async {
    try {
      await _serial(() async {
        _socket.write('QUIT\r\n');
        await _socket.flush();
      }).timeout(const Duration(seconds: 2));
    } catch (_) {}
    _socket.destroy();
  }

  Future<T> _serial<T>(Future<T> Function() f) {
    final run = _lock.then((_) {
      if (_closed) throw const SocketException('FTP connection closed');
      return f();
    });
    _lock = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// PASV, connect, send [cmd], then TLS on the data connection. The X1C
  /// only starts TLS there once it has the command, so the handshake must
  /// not be awaited before sending it (the A1 mini doesn't mind either way).
  Future<SecureSocket> _transfer(String cmd) async {
    final p = await _command('PASV');
    if (p.code != 227) throw FtpError(p);
    final m = RegExp(r'(\d+),(\d+),(\d+),(\d+),(\d+),(\d+)').firstMatch(p.text);
    if (m == null) throw FtpError(p);
    final dataPort = int.parse(m[5]!) * 256 + int.parse(m[6]!);
    // Connect to the host we know, not the address in the reply, so this
    // also works through a VPN.
    final raw = await Socket.connect(_host, dataPort, timeout: const Duration(seconds: 10));
    final secured = SecureSocket.secure(
      raw,
      host: _host,
      onBadCertificate: pinChecker(_pin, (_) {}),
    );
    secured.then((_) => _log?.call('data TLS up'), onError: (Object e) => _log?.call('data TLS failed: $e'));
    secured.ignore(); // awaited below; don't report an error twice
    final r = await _command(cmd);
    if (r.code != 150 && r.code != 125) {
      raw.destroy();
      throw FtpError(r);
    }
    return secured.timeout(const Duration(seconds: 15));
  }

  /// Reads a data connection to its end. A server that refuses the data
  /// connection may leave it open and silent (vsFTPd wanting TLS session
  /// reuse), hence the idle timeout.
  static Future<Uint8List> _readAll(Socket s) async {
    final b = BytesBuilder(copy: false);
    await for (final c in s.timeout(const Duration(seconds: 15), onTimeout: (sink) {
      s.destroy();
      sink.addError(const FtpDataRefused());
      sink.close();
    })) {
      b.add(c);
    }
    return b.takeBytes();
  }

  Future<FtpReply> _command(String cmd) async {
    _log?.call('> ${cmd.startsWith('PASS') ? 'PASS ***' : cmd}');
    _socket.write('$cmd\r\n');
    await _socket.flush();
    return _reply();
  }

  Future<FtpReply> _expect(String? cmd, Set<int> codes) async {
    final r = cmd == null ? await _reply() : await _command(cmd);
    if (!codes.contains(r.code)) throw FtpError(r);
    return r;
  }

  /// One reply, multi-line ones included ("123-…" up to "123 …").
  Future<FtpReply> _reply() async {
    Future<String> next() async {
      if (!await _lines.moveNext().timeout(const Duration(seconds: 20))) {
        throw const SocketException('FTP connection closed');
      }
      return _lines.current;
    }

    final first = await next();
    final code = int.tryParse(first.length >= 3 ? first.substring(0, 3) : '') ?? 0;
    final text = StringBuffer(first.length > 4 ? first.substring(4) : '');
    if (first.length > 3 && first[3] == '-') {
      while (true) {
        final l = await next();
        if (l.startsWith('$code ')) break;
        text.writeln(l);
      }
    }
    _log?.call('< $first');
    return FtpReply(code, text.toString());
  }
}

class FtpReply {
  const FtpReply(this.code, this.text);
  final int code;
  final String text;
  @override
  String toString() => '$code $text';
}

class FtpError implements Exception {
  const FtpError(this.reply);
  final FtpReply reply;
  @override
  String toString() => 'The printer\'s file server said: $reply';
}

class FtpDataRefused implements Exception {
  const FtpDataRefused();
  @override
  String toString() => 'The printer opened no file data connection (it may need TLS session reuse)';
}

class FtpLoginFailed implements Exception {
  const FtpLoginFailed();
  @override
  String toString() => 'The printer did not accept the access code for files';
}

/// One line of a Unix-style LIST:
/// `-rw-rw-rw-   1 root  root   120260 Dec 11 17:37 ornament_striped.gcode.3mf`
class FtpEntry {
  const FtpEntry({required this.name, required this.isDir, this.size, this.modified});

  final String name;
  final bool isDir;
  final int? size;

  /// Local time on the printer; a date without a year means within the
  /// last six months, as `ls` does.
  final DateTime? modified;

  static final _line = RegExp(
    r'^([d\-l])\S*\s+\d+\s+\S+\s+\S+\s+(\d+)\s+([A-Z][a-z]{2})\s+(\d{1,2})\s+(\d{1,2}:\d{2}|\d{4})\s(.+)$',
  );
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static FtpEntry? parse(String line, {DateTime? now}) {
    final m = _line.firstMatch(line.trimRight());
    if (m == null) return null;
    final name = m[6]!;
    if (name == '.' || name == '..') return null;
    final month = _months.indexOf(m[3]!) + 1;
    final day = int.parse(m[4]!);
    DateTime? when;
    if (month > 0) {
      final t = m[5]!;
      if (t.contains(':')) {
        final today = now ?? DateTime.now();
        final hm = t.split(':');
        var d = DateTime(today.year, month, day, int.parse(hm[0]), int.parse(hm[1]));
        if (d.isAfter(today.add(const Duration(days: 1)))) {
          d = DateTime(today.year - 1, month, day, d.hour, d.minute);
        }
        when = d;
      } else {
        when = DateTime(int.parse(t), month, day);
      }
    }
    return FtpEntry(name: name, isDir: m[1] == 'd', size: int.parse(m[2]!), modified: when);
  }
}
