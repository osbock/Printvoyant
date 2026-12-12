#if os(macOS)
import FlutterMacOS
#else
import Flutter
#endif
import Foundation

/// The `printvoyant/ftps` method channel (lib/…/native_ftps.dart) on iOS
/// and macOS (the macOS target compiles this file and FtpsSession.swift),
/// as android/…/NativeFtps.kt does it: each call is its own login, run one
/// at a time off the main thread.
final class NativeFtps {
  static let channel = "printvoyant/ftps"

  private let queue = DispatchQueue(label: "printvoyant.ftps")

  static func register(with messenger: FlutterBinaryMessenger) {
    let handler = NativeFtps()
    FlutterMethodChannel(name: channel, binaryMessenger: messenger)
      .setMethodCallHandler { call, result in handler.handle(call, result: result) }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "list" || call.method == "read" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let args = call.arguments as? [String: Any], let host = args["host"] as? String else {
      result(FlutterError(code: "args", message: "host", details: nil))
      return
    }
    let code = args["code"] as? String ?? ""
    let pin = args["pin"] as? String
    queue.async {
      do {
        let s = try FtpsSession(host: host, code: code, pin: pin, log: { NSLog("PrintvoyantFtps %@", $0) })
        defer { s.close() }
        let value: Any
        if call.method == "list" {
          value = try s.list(args["dir"] as? String ?? "/")
        } else {
          guard let path = args["path"] as? String else { throw FtpsError("No path") }
          value = FlutterStandardTypedData(bytes: try s.read(path, max: args["max"] as? Int ?? 128 * 1024))
        }
        DispatchQueue.main.async { result(value) }
      } catch {
        NSLog("PrintvoyantFtps %@ failed: %@", call.method, "\(error)")
        DispatchQueue.main.async { result(FlutterError(code: "ftps", message: "\(error)", details: nil)) }
      }
    }
  }
}
