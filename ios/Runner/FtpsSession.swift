import Foundation
import OpenSSL

/// FTPS for Bambu printers whose server (vsFTPd on the X1C) requires data
/// connections to resume the control connection's TLS session (spec §6.3).
/// The iOS twin of android/…/NativeFtps.kt. Dart's TLS can't resume
/// sessions, and Apple's TLS can't be told to resume a given session on
/// another port. The printer's TLS has no extended master secret, so
/// resuming is "legacy resumption"; OpenSSL's client does that when handed
/// the session (SSL_set_session). The certificate is checked against the
/// same pin as MQTT.
///
/// No Flutter here: tool/ios_ftps_probe compiles this file on the Mac too.
/// Blocking: call it off the main thread. One session is one login.
final class FtpsSession {
  static let defaultPort: UInt16 = 990

  private let host: String
  private let pin: String?
  private let log: (String) -> Void
  private var fd: Int32 = -1
  private var ctl: OpaquePointer?
  private var ctlSession: OpaquePointer?
  private var pending = [UInt8]()

  init(host: String, code: String, pin: String?, port: UInt16 = defaultPort,
       log: @escaping (String) -> Void = { _ in }) throws {
    self.host = host
    self.pin = pin?.lowercased()
    self.log = log
    do {
      fd = try Self.connect(host, port)
      ctl = try handshake(fd, resume: nil).ssl
      ctlSession = SSL_get1_session(ctl)
      try expect(nil, 220)
      let u = try command("USER bblp")
      if u.code == 331 {
        let p = try command("PASS \(code)")
        if p.code == 530 { throw FtpsError("The printer did not accept the access code for files") }
        if p.code != 230 { throw FtpsError("PASS: \(p.text)") }
      }
      try expect("PBSZ 0", 200)
      try expect("PROT P", 200)
      try expect("TYPE I", 200)
    } catch {
      close()
      throw error
    }
  }

  /// The lines of a LIST of [dir].
  func list(_ dir: String) throws -> [String] {
    let data = try transfer("LIST \(dir.hasPrefix("/") ? dir : "/" + dir)")
    let bytes: [UInt8]
    do { bytes = try readUpTo(data.ssl, max: Int.max) } catch { closeData(data); throw error }
    closeData(data)
    try expect(nil, 226, 250)
    return String(decoding: bytes, as: UTF8.self)
      .split(whereSeparator: { $0 == "\n" || $0 == "\r\n" })
      .map { $0.hasSuffix("\r") ? String($0.dropLast()) : String($0) }
      .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
  }

  /// The first [max] bytes of [path] (all of it if smaller). After stopping
  /// early the server may answer 426; either way this session ends here.
  func read(_ path: String, max: Int) throws -> Data {
    let data = try transfer("RETR \(path.hasPrefix("/") ? path : "/" + path)")
    defer { closeData(data) }
    return Data(try readUpTo(data.ssl, max: max))
  }

  func close() {
    if ctl != nil { _ = try? write(ctl!, "QUIT\r\n") }
    if let s = ctl { SSL_shutdown(s); SSL_free(s); ctl = nil }
    if let s = ctlSession { SSL_SESSION_free(s); ctlSession = nil }
    if fd >= 0 { Darwin.close(fd); fd = -1 }
  }

  deinit { close() }

  // MARK: Data connections

  private struct DataConnection { let fd: Int32; let ssl: OpaquePointer }

  private func transfer(_ cmd: String) throws -> DataConnection {
    let p = try command("PASV")
    guard p.code == 227, let port = Self.pasvPort(p.text) else { throw FtpsError("PASV: \(p.text)") }
    // Like the Android side: the printer's own address, not the one in PASV.
    let dfd = try Self.connect(host, port)
    do {
      let r = try command(cmd)
      if r.code != 150 && r.code != 125 { throw FtpsError("\(cmd): \(r.text)") }
      let (ssl, resumed) = try handshake(dfd, resume: ctlSession)
      log("data TLS up, session resumed: \(resumed)")
      return DataConnection(fd: dfd, ssl: ssl)
    } catch {
      Darwin.close(dfd)
      throw error
    }
  }

  private func closeData(_ d: DataConnection) {
    SSL_shutdown(d.ssl)
    SSL_free(d.ssl)
    Darwin.close(d.fd)
  }

  private func readUpTo(_ ssl: OpaquePointer, max: Int) throws -> [UInt8] {
    var out = [UInt8]()
    var chunk = [UInt8](repeating: 0, count: 16384)
    while out.count < max {
      let n = try sslRead(ssl, &chunk, Swift.min(chunk.count, max - out.count))
      if n == 0 { break }
      out.append(contentsOf: chunk[0..<n])
    }
    return out
  }

  static func pasvPort(_ text: String) -> UInt16? {
    let re = try! NSRegularExpression(pattern: #"(\d+),(\d+),(\d+),(\d+),(\d+),(\d+)"#)
    guard let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let hi = Int(text[Range(m.range(at: 5), in: text)!]),
          let lo = Int(text[Range(m.range(at: 6), in: text)!]),
          hi < 256, lo < 256 else { return nil }
    return UInt16(hi * 256 + lo)
  }

  // MARK: Control connection

  private struct Reply { let code: Int; let text: String }

  @discardableResult
  private func command(_ cmd: String) throws -> Reply {
    log("> " + (cmd.hasPrefix("PASS") ? "PASS ***" : cmd))
    try write(ctl!, cmd + "\r\n")
    return try reply()
  }

  @discardableResult
  private func expect(_ cmd: String?, _ codes: Int...) throws -> Reply {
    let r = try cmd.map(command) ?? reply()
    if !codes.contains(r.code) { throw FtpsError("\(cmd ?? "reply"): \(r.code) \(r.text)") }
    return r
  }

  private func reply() throws -> Reply {
    guard let first = try readLine() else { throw FtpsError("FTP connection closed") }
    log("< " + first)
    let code = Int(first.prefix(3)) ?? 0
    if first.count > 3 && first[first.index(first.startIndex, offsetBy: 3)] == "-" {
      while let l = try readLine(), !l.hasPrefix("\(code) ") {}
    }
    return Reply(code: code, text: first.count > 4 ? String(first.dropFirst(4)) : "")
  }

  private func readLine() throws -> String? {
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      if let i = pending.firstIndex(of: 10) {
        var line = Array(pending[..<i])
        pending.removeSubrange(...i)
        if line.last == 13 { line.removeLast() }
        return String(decoding: line, as: UTF8.self)
      }
      let n = try sslRead(ctl!, &chunk, chunk.count)
      if n == 0 { return nil }
      pending.append(contentsOf: chunk[0..<n])
    }
  }

  // MARK: TLS

  /// TLS 1.2 like the Android client; no CA check, the pin decides.
  private static let ctx: OpaquePointer = {
    let c = SSL_CTX_new(TLS_client_method())!
    _ = SSL_CTX_ctrl(c, SSL_CTRL_SET_MAX_PROTO_VERSION, Int(TLS1_2_VERSION), nil)
    SSL_CTX_set_verify(c, SSL_VERIFY_NONE, nil)
    // SSL_OP_IGNORE_UNEXPECTED_EOF (a function-like macro Swift can't see):
    // a data connection closed without close_notify is still the end.
    _ = SSL_CTX_set_options(c, UInt64(1) << 7)
    return c
  }()

  private func handshake(_ fd: Int32, resume: OpaquePointer?) throws -> (ssl: OpaquePointer, resumed: Bool) {
    guard let ssl = SSL_new(Self.ctx) else { throw Self.tlsError("SSL_new") }
    SSL_set_fd(ssl, fd)
    if let resume { SSL_set_session(ssl, resume) }
    if SSL_connect(ssl) != 1 {
      let e = Self.tlsError("TLS")
      SSL_free(ssl)
      throw e
    }
    if let pin, !pin.isEmpty, Self.certSha256(ssl) != pin {
      SSL_free(ssl)
      throw FtpsError("The printer's certificate changed")
    }
    return (ssl, SSL_session_reused(ssl) == 1)
  }

  /// SHA-256 of the server certificate's DER, lowercase hex (as tls_pin.dart).
  static func certSha256(_ ssl: OpaquePointer) -> String? {
    guard let cert = SSL_get1_peer_certificate(ssl) else { return nil }
    defer { X509_free(cert) }
    let len = i2d_X509(cert, nil)
    guard len > 0 else { return nil }
    var der = [UInt8](repeating: 0, count: Int(len))
    der.withUnsafeMutableBufferPointer { b in
      var p = b.baseAddress
      _ = i2d_X509(cert, &p)
    }
    var md = [UInt8](repeating: 0, count: Int(EVP_MAX_MD_SIZE))
    var mdLen: UInt32 = 0
    guard EVP_Digest(der, der.count, &md, &mdLen, EVP_sha256(), nil) == 1 else { return nil }
    return md.prefix(Int(mdLen)).map { String(format: "%02x", $0) }.joined()
  }

  /// Bytes read into [buf] (at most [max]); 0 at the end of the stream.
  private func sslRead(_ ssl: OpaquePointer, _ buf: inout [UInt8], _ max: Int) throws -> Int {
    let n = buf.withUnsafeMutableBytes { SSL_read(ssl, $0.baseAddress, Int32(max)) }
    if n > 0 { return Int(n) }
    let err = SSL_get_error(ssl, n)
    if err == SSL_ERROR_ZERO_RETURN { return 0 }
    if err == SSL_ERROR_SYSCALL && (errno == EAGAIN || errno == EWOULDBLOCK) {
      throw FtpsError("The printer stopped answering")
    }
    throw Self.tlsError("read")
  }

  private func write(_ ssl: OpaquePointer, _ s: String) throws {
    var bytes = Array(s.utf8)
    var off = 0
    while off < bytes.count {
      let n = bytes.withUnsafeMutableBytes { SSL_write(ssl, $0.baseAddress! + off, Int32($0.count - off)) }
      if n <= 0 { throw Self.tlsError("write") }
      off += Int(n)
    }
  }

  private static func tlsError(_ what: String) -> FtpsError {
    var parts = [String]()
    while case let e = ERR_get_error(), e != 0 {
      var buf = [CChar](repeating: 0, count: 256)
      ERR_error_string_n(e, &buf, buf.count)
      parts.append(String(cString: buf))
    }
    if parts.isEmpty && errno != 0 { parts.append(String(cString: strerror(errno))) }
    return FtpsError("\(what): \(parts.isEmpty ? "connection closed" : parts.joined(separator: "; "))")
  }

  // MARK: Sockets

  /// A blocking TCP socket: 10 s to connect, 20 s per read or write.
  private static func connect(_ host: String, _ port: UInt16) throws -> Int32 {
    var hints = addrinfo()
    hints.ai_family = AF_UNSPEC
    hints.ai_socktype = SOCK_STREAM
    var res: UnsafeMutablePointer<addrinfo>?
    let rc = getaddrinfo(host, String(port), &hints, &res)
    guard rc == 0, let first = res else {
      throw FtpsError("Can't find \(host): \(String(cString: gai_strerror(rc)))")
    }
    defer { freeaddrinfo(first) }
    var why = "no address"
    var ai: UnsafeMutablePointer<addrinfo>? = first
    while let a = ai {
      let fd = socket(a.pointee.ai_family, a.pointee.ai_socktype, a.pointee.ai_protocol)
      if fd >= 0 {
        if connect(fd, a.pointee.ai_addr, a.pointee.ai_addrlen, timeoutMs: 10_000) { return fd }
        why = String(cString: strerror(errno))
        Darwin.close(fd)
      }
      ai = a.pointee.ai_next
    }
    throw FtpsError("Can't connect to \(host):\(port): \(why)")
  }

  private static func connect(_ fd: Int32, _ addr: UnsafePointer<sockaddr>, _ len: socklen_t,
                              timeoutMs: Int32) -> Bool {
    let flags = fcntl(fd, F_GETFL, 0)
    _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    if Darwin.connect(fd, addr, len) != 0 {
      guard errno == EINPROGRESS else { return false }
      var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
      let n = poll(&p, 1, timeoutMs)
      if n == 0 { errno = ETIMEDOUT; return false }
      if n < 0 { return false }
      var err: Int32 = 0
      var l = socklen_t(MemoryLayout<Int32>.size)
      getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &l)
      if err != 0 { errno = err; return false }
    }
    _ = fcntl(fd, F_SETFL, flags)
    var tv = timeval(tv_sec: 20, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var one: Int32 = 1
    // A write after the printer hangs up must fail, not kill the app.
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    return true
  }
}

struct FtpsError: Error, CustomStringConvertible {
  let description: String
  init(_ description: String) { self.description = description }
}
