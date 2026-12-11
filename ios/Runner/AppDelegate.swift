import Flutter
import ReplayKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "GoretoCallRecorder") {
      CallRecorderChannel.register(messenger: registrar.messenger())
    }
  }
}

/// Records the call screen with ReplayKit (app screen, app sound and the
/// microphone). Only used after both people in a call agreed to record.
final class CallRecorderChannel {
  private static var channel: FlutterMethodChannel?

  static func register(messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "com.nex.ekloapp/recorder", binaryMessenger: messenger)
    ch.setMethodCallHandler { call, result in
      let rec = RPScreenRecorder.shared()
      switch call.method {
      case "start":
        guard rec.isAvailable else { result(false); return }
        if rec.isRecording { result(true); return }
        rec.isMicrophoneEnabled = true
        rec.startRecording { error in
          DispatchQueue.main.async { result(error == nil) }
        }
      case "stop":
        guard rec.isRecording else { result(nil); return }
        let name = "Goreto_call_\(Int(Date().timeIntervalSince1970)).mp4"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        rec.stopRecording(withOutput: url) { error in
          DispatchQueue.main.async { result(error == nil ? url.path : nil) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
  }
}
