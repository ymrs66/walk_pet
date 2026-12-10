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
}
