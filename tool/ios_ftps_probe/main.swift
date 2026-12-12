// Dev probe (not part of the app): runs ios/Runner/FtpsSession.swift on the
// Mac against a printer set up in print3d. The access code is read from the
// print3d profile and never printed. Build and run with
// tool/ios_ftps_probe/run.sh <profile> <pin>
import Foundation

let args = CommandLine.arguments
guard args.count >= 2 else {
  print("usage: run.sh <print3d profile> [pin] | run.sh --host H --port P --code-file F [pin]")
  exit(2)
}

var host: String
var port = FtpsSession.defaultPort
var code: String
var pin: String?
if args[1] == "--host" {
  host = args[2]
  port = UInt16(args[4])!
  code = try String(contentsOfFile: args[6], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
  pin = args.count > 7 ? args[7] : nil
} else {
  let dir = "\(NSHomeDirectory())/.config/print3d/profiles/\(args[1])"
  let json = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "\(dir)/printer.json"))) as! [String: Any]
  host = json["host"] as! String
  code = try String(contentsOfFile: "\(dir)/access.code", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
  pin = args.count > 2 ? args[2] : nil
}

func session() throws -> FtpsSession {
  try FtpsSession(host: host, code: code, pin: pin, port: port, log: { print("  \($0)") })
}

func time<T>(_ what: String, _ f: () throws -> T) rethrows -> T {
  let t = Date()
  let v = try f()
  print("\(what): \(Int(Date().timeIntervalSince(t) * 1000)) ms")
  return v
}

do {
  let lines = try time("LIST /") { let s = try session(); defer { s.close() }; return try s.list("/") }
  print("\(lines.count) entries")
  lines.prefix(6).forEach { print("  \($0)") }
  let files = lines.filter { $0.hasPrefix("-") }.compactMap { l -> (name: String, size: Int)? in
    let f = l.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: true)
    guard f.count == 9, let size = Int(f[4]), size > 0 else { return nil }
    return (String(f[8]), size)
  }
  if let f = files.first(where: { $0.name.hasSuffix(".3mf") }) ?? files.first {
    for max in [64 * 1024, 1024 * 1024] {
      let d = try time("RETR front of \"\(f.name)\" (\(f.size) B), max \(max)") {
        let s = try session(); defer { s.close() }; return try s.read(f.name, max: max)
      }
      print("  read \(d.count) B, starts \(d.prefix(4).map { String(format: "%02x", $0) }.joined())")
    }
  }
  if pin != nil {
    do {
      _ = try FtpsSession(host: host, code: code, pin: String(repeating: "0", count: 64), port: port)
      print("WRONG: a wrong pin was accepted")
    } catch { print("wrong pin refused: \(error)") }
  }
  do {
    _ = try FtpsSession(host: host, code: "wrong-code", pin: pin, port: port)
    print("WRONG: a wrong access code was accepted")
  } catch { print("wrong code refused: \(error)") }
} catch {
  print("FAILED: \(error)")
  exit(1)
}
