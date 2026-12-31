import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var audioPlayer: AVAudioPlayer?
  private var tempAudioURL: URL?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    if let playerMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "AegisPlayer")?.messenger() {
      let playerChannel = FlutterMethodChannel(name: "aegis/player", binaryMessenger: playerMessenger)
      playerChannel.setMethodCallHandler { [weak self] call, result in
        self?.handlePlayerCall(call, result: result)
      }
    }

    if let updaterMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "AegisUpdater")?.messenger() {
      let updaterChannel = FlutterMethodChannel(name: "aegis/updater", binaryMessenger: updaterMessenger)
      updaterChannel.setMethodCallHandler { [weak self] call, result in
        self?.handleUpdaterCall(call, result: result)
      }
    }
  }

  private func handlePlayerCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "play":
      guard let args = call.arguments as? [String: Any],
            let b64 = args["base64"] as? String,
            let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
        result(FlutterError(code: "INVALID_AUDIO", message: "Invalid base64 audio payload", details: nil))
        return
      }
      let ext = (args["ext"] as? String)?.isEmpty == false ? (args["ext"] as! String) : "m4a"
      do {
        stopPlayback()
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try AVAudioSession.sharedInstance().setActive(true)
        let url = FileManager.default.temporaryDirectory
          .appendingPathComponent("play_\(Int(Date().timeIntervalSince1970 * 1000)).\(ext)")
        try data.write(to: url, options: .atomic)
        let player = try AVAudioPlayer(contentsOf: url)
        player.prepareToPlay()
        player.play()
        audioPlayer = player
        tempAudioURL = url
        result(true)
      } catch {
        result(FlutterError(code: "PLAY_FAILED", message: error.localizedDescription, details: nil))
      }
    case "stop":
      stopPlayback()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func stopPlayback() {
    audioPlayer?.stop()
    audioPlayer = nil
    if let url = tempAudioURL {
      try? FileManager.default.removeItem(at: url)
      tempAudioURL = nil
    }
  }

  private func handleUpdaterCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getAppInfo":
      let info = Bundle.main.infoDictionary
      let versionName = info?["CFBundleShortVersionString"] as? String ?? "0.0.0"
      let buildStr = info?["CFBundleVersion"] as? String ?? "1"
      let buildNumber = Int(buildStr) ?? 1
      result([
        "versionName": versionName,
        "buildNumber": buildNumber,
        "platform": "ios",
        "packageName": Bundle.main.bundleIdentifier ?? "com.aegis.adminApp",
      ])
    case "openExternalUrl":
      guard let args = call.arguments as? [String: Any],
            let urlStr = args["url"] as? String,
            let url = URL(string: urlStr) else {
        result(false)
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.open(url, options: [:]) { success in
          result(success)
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
