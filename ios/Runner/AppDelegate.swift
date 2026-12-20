import AVFoundation
import Flutter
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

    // 保存先（Phase 1b：健康データ用 DB をバックアップの対象外に置く）
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "WalkPetStorage") {
      let channel = FlutterMethodChannel(
        name: "com.ymdev.walk_pet/storage", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        if call.method == "excludeFromBackup" {
          // ゲーム用 DB のフォルダも対象外にする（案D。報告書106）
          let args = call.arguments as? [String: Any]
          let paths = args?["paths"] as? [String] ?? []
          result(AppDelegate.excludeFromBackup(paths))
          return
        }
        if call.method == "transferDirectory" {
          // 機種変更の引き継ぎ用のファイルだけを置くフォルダ（バックアップに入る）
          let base = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true)
          result(base?.appendingPathComponent("Transfer", isDirectory: true).path)
          return
        }
        guard call.method == "healthDataDirectory" else {
          result(FlutterMethodNotImplemented)
          return
        }
        do {
          result(try AppDelegate.healthDataDirectory())
        } catch {
          result(FlutterError(
            code: "STORAGE_ERROR", message: error.localizedDescription, details: nil))
        }
      }
    }

    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "WalkPetAudio") {
      setUpAudio(registrar.messenger())
    }
  }

  // MARK: - 音の優先権

  /// BGM とほかのアプリの音楽を重ねないための、足りない所だけ（再生は audioplayers）。
  /// - `release`：BGM を止めたあと、優先権を返したことをほかのアプリに知らせる
  ///   （再開するかどうかは、そのアプリが決める）
  /// - `interruption`：着信・ほかのアプリの再生・イヤホンが外れたことを Dart に知らせる
  private func setUpAudio(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.ymdev.walk_pet/audio", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "release" else {
        result(FlutterMethodNotImplemented)
        return
      }
      do {
        try AVAudioSession.sharedInstance().setActive(
          false, options: .notifyOthersOnDeactivation)
        result(nil)
      } catch {
        result(FlutterError(
          code: "AUDIO_ERROR", message: error.localizedDescription, details: nil))
      }
    }
    let center = NotificationCenter.default
    center.addObserver(
      forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
    ) { note in
      guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
        let type = AVAudioSession.InterruptionType(rawValue: raw)
      else { return }
      if type == .began {
        // 裏で休んでいただけ（戻ったときに届く）なら、割り込みとして扱わない
        if #available(iOS 14.5, *),
          let why = note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt,
          why == AVAudioSession.InterruptionReason.appWasSuspended.rawValue
        {
          return
        }
        channel.invokeMethod("interruption", arguments: true)
        return
      }
      let options = AVAudioSession.InterruptionOptions(
        rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
      if options.contains(.shouldResume) {
        channel.invokeMethod("interruption", arguments: false)
      }
    }
    center.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
    ) { note in
      guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
        AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable
      else { return }
      // イヤホンが外れた：スピーカーから急に鳴らさない
      channel.invokeMethod("interruption", arguments: true)
    }
  }

  /// 健康データ（日別の歩数など）を置くフォルダ：Application Support/HealthData。
  /// フォルダに isExcludedFromBackup を設定し、iCloud・パソコンへのバックアップの対象外にする
  /// （App Store Review Guidelines 5.1.3(ii)）。
  static func healthDataDirectory() throws -> [String: Any] {
    let base = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true)
    var dir = base.appendingPathComponent("HealthData", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try dir.setResourceValues(values)
    let check = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey])
    return ["path": dir.path, "backupExcluded": check.isExcludedFromBackup ?? false]
  }

  /// 指定したファイル・フォルダに isExcludedFromBackup を付ける（移動・削除はしない）。
  /// すべてに付けられ、付いていることを読み直して確かめられたら true。
  /// 存在しないパス・空の指定は false（「付けた」と誤って報告しない）。
  /// フォルダに付けると、その下のファイル（後からできるものも）も対象外になる。
  static func excludeFromBackup(_ paths: [String]) -> Bool {
    if paths.isEmpty { return false }
    var ok = true
    for path in paths {
      guard FileManager.default.fileExists(atPath: path) else {
        ok = false
        continue
      }
      var url = URL(fileURLWithPath: path)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      do {
        try url.setResourceValues(values)
        let check = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        if check.isExcludedFromBackup != true { ok = false }
      } catch {
        ok = false
      }
    }
    return ok
  }
}
