import '../../core/clock.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:health/health.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/health_permission_status.dart';

/// health プラグインのラッパー
///
/// プラグインの直接利用を datasource 層に閉じ込め、
/// repository / provider からはこのクラス経由でアクセスする。
class HealthDatasource {
  final Health _health = Health();
  bool _configured = false;

  /// Android ネイティブとの通信チャネル
  static const _channel = MethodChannel('com.ymdev.walk_pet/health_connect');

  /// health プラグインの初期化
  Future<void> configure() async {
    if (_configured) return;
    debugPrint('[HealthDatasource] configure() 開始');
    await _health.configure();
    _configured = true;
    debugPrint('[HealthDatasource] configure() 完了');
  }

  // =============================================================
  // Health Connect 可否判定 (Android 専用)
  // =============================================================

  /// Android: Health Connect の利用可否を詳細に判定
  /// iOS: 常に null (HealthKit は OS 標準のため利用可能)
  ///
  /// 戻り値:
  ///   null            → 利用可能 (正常続行)
  ///   unavailable     → 未対応 / 未インストール
  ///   updateRequired  → 更新が必要
  ///   error           → 判定中にエラー
  Future<HealthPermissionStatus?> checkHealthConnectStatus() async {
    if (!Platform.isAndroid) return null; // iOS は常に利用可能

    try {
      // Android version 情報を出力
      debugPrint('[HealthDatasource] ===== Health Connect 可否判定 =====');
      debugPrint('[HealthDatasource] Platform.operatingSystemVersion=${Platform.operatingSystemVersion}');

      // MethodChannel で正確な SDK int を取得
      int? sdkInt;
      try {
        sdkInt = await _channel.invokeMethod<int>('getAndroidSdkInt');
      } catch (_) {
        // MethodChannel 未接続時は無視
      }
      debugPrint('[HealthDatasource] Android SDK_INT=$sdkInt');

      final status = await _health.getHealthConnectSdkStatus();
      debugPrint('[HealthDatasource] getHealthConnectSdkStatus() → $status');

      switch (status) {
        case HealthConnectSdkStatus.sdkAvailable:
          debugPrint('[HealthDatasource] → SDK 利用可能');
          return null; // 正常続行

        case HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired:
          debugPrint('[HealthDatasource] → SDK 更新が必要');
          return HealthPermissionStatus.updateRequired;

        default:
          // sdkUnavailable, null, その他
          debugPrint('[HealthDatasource] → SDK 利用不可 (status=$status)');
          return HealthPermissionStatus.unavailable;
      }
    } catch (e, stackTrace) {
      debugPrint('[HealthDatasource] Health Connect check error: $e');
      debugPrint('[HealthDatasource] stackTrace: $stackTrace');
      return HealthPermissionStatus.error;
    }
  }

  /// 後方互換: bool を返す簡易版
  Future<bool> isHealthConnectAvailable() async {
    final status = await checkHealthConnectStatus();
    return status == null; // null = 利用可能
  }

  // =============================================================
  // ACTIVITY_RECOGNITION 権限 (Android 専用)
  // =============================================================

  /// Android: ACTIVITY_RECOGNITION ランタイム権限を要求
  /// iOS では呼ばない (HealthKit は別途 requestAuthorization で処理)
  ///
  /// 戻り値:
  ///   null               → 許可された (正常続行)
  ///   denied             → 拒否 (再要求可能)
  ///   permanentlyDenied  → 永続拒否 (ダイアログ非表示)
  ///   error              → エラー
  Future<HealthPermissionStatus?> _requestActivityRecognition() async {
    if (!Platform.isAndroid) return null;

    try {
      debugPrint('[HealthDatasource] ===== ACTIVITY_RECOGNITION 権限要求 =====');

      // request 前の状態を確認
      final preStatus = await Permission.activityRecognition.status;
      debugPrint('[HealthDatasource] request 前: status=$preStatus');
      debugPrint('[HealthDatasource]   isGranted=${preStatus.isGranted}');
      debugPrint('[HealthDatasource]   isDenied=${preStatus.isDenied}');
      debugPrint('[HealthDatasource]   isPermanentlyDenied=${preStatus.isPermanentlyDenied}');
      debugPrint('[HealthDatasource]   isRestricted=${preStatus.isRestricted}');
      debugPrint('[HealthDatasource]   isLimited=${preStatus.isLimited}');

      // 既に許可済みならスキップ
      if (preStatus.isGranted) {
        debugPrint('[HealthDatasource] → 既に許可済み');
        return null;
      }

      // 既に永続拒否なら request しても意味がない
      if (preStatus.isPermanentlyDenied) {
        debugPrint('[HealthDatasource] → request 前に既に permanentlyDenied');
        return HealthPermissionStatus.permanentlyDenied;
      }

      // 権限要求
      debugPrint('[HealthDatasource] Permission.activityRecognition.request() 実行中...');
      final result = await Permission.activityRecognition.request();
      debugPrint('[HealthDatasource] request 結果: $result');
      debugPrint('[HealthDatasource]   isGranted=${result.isGranted}');
      debugPrint('[HealthDatasource]   isDenied=${result.isDenied}');
      debugPrint('[HealthDatasource]   isPermanentlyDenied=${result.isPermanentlyDenied}');
      debugPrint('[HealthDatasource]   isRestricted=${result.isRestricted}');
      debugPrint('[HealthDatasource]   isLimited=${result.isLimited}');

      if (result.isGranted) {
        debugPrint('[HealthDatasource] → 許可された');
        return null;
      }

      if (result.isPermanentlyDenied) {
        debugPrint('[HealthDatasource] → 永続拒否 (permanentlyDenied)');
        return HealthPermissionStatus.permanentlyDenied;
      }

      debugPrint('[HealthDatasource] → 拒否 (denied)');
      return HealthPermissionStatus.denied;
    } catch (e, stackTrace) {
      debugPrint('[HealthDatasource] ACTIVITY_RECOGNITION error: $e');
      debugPrint('[HealthDatasource] stackTrace: $stackTrace');
      return HealthPermissionStatus.error;
    }
  }

  // =============================================================
  // 歩数読み取り権限
  // =============================================================

  /// 歩数読み取り権限をリクエスト
  Future<HealthPermissionStatus> requestStepPermission() async {
    debugPrint('[HealthDatasource] ===== requestStepPermission() 開始 =====');
    try {
      // Android: Health Connect が利用できるか先にチェック
      if (Platform.isAndroid) {
        final hcStatus = await checkHealthConnectStatus();
        debugPrint('[HealthDatasource] checkHealthConnectStatus() → $hcStatus');

        if (hcStatus != null) {
          // null でなければ問題あり → そのステータスを返す
          debugPrint('[HealthDatasource] → Health Connect 利用不可: $hcStatus');
          return hcStatus;
        }

        // Android: ACTIVITY_RECOGNITION 権限を要求
        final arStatus = await _requestActivityRecognition();
        debugPrint('[HealthDatasource] _requestActivityRecognition() → $arStatus');

        if (arStatus != null) {
          // null でなければ問題あり → そのステータスを返す
          debugPrint('[HealthDatasource] → ACTIVITY_RECOGNITION 問題: $arStatus');
          return arStatus;
        }
      } else {
        // iOS: HealthKit は常に利用可能
        debugPrint('[HealthDatasource] iOS: HealthKit フロー');
      }

      await configure();

      final types = [HealthDataType.STEPS];
      final permissions = [HealthDataAccess.READ];

      debugPrint('[HealthDatasource] requestAuthorization() 実行中...');
      final granted = await _health.requestAuthorization(
        types,
        permissions: permissions,
      );

      final result = interpretRequestResult(granted, isIOS: Platform.isIOS);
      debugPrint('[HealthDatasource] requestAuthorization() → $result (granted=$granted)');
      return result;
    } catch (e, stackTrace) {
      debugPrint('[HealthDatasource] requestStepPermission() error: $e');
      debugPrint('[HealthDatasource] stackTrace: $stackTrace');
      return HealthPermissionStatus.error;
    }
  }

  /// `requestAuthorization` の結果を権限状態に変換する（Phase 1a 手順8）
  ///
  /// iOS の `true` は「許可を求める画面を出せた」という意味で、読み取りが許可されたかは
  /// わからないため [HealthPermissionStatus.requested] にする。Android は従来どおり。
  @visibleForTesting
  static HealthPermissionStatus interpretRequestResult(bool granted,
      {required bool isIOS}) {
    if (!granted) return HealthPermissionStatus.denied;
    return isIOS
        ? HealthPermissionStatus.requested
        : HealthPermissionStatus.granted;
  }

  /// `hasPermissions` の結果を権限状態に変換する（Phase 1a 手順8）
  ///
  /// iOS の読み取り権限では `hasPermissions` が null を返す（OS が教えない）。
  /// これを「未許可」と決めつけず [HealthPermissionStatus.notDetermined] にする。
  /// Android は従来どおり（true → 許可、それ以外 → 未許可）。
  @visibleForTesting
  static HealthPermissionStatus interpretHasPermissions(bool? has,
      {required bool isIOS}) {
    if (has == true) return HealthPermissionStatus.granted;
    if (has == null && isIOS) return HealthPermissionStatus.notDetermined;
    return HealthPermissionStatus.denied;
  }

  /// 権限状態を確認 (権限要求なし)
  Future<HealthPermissionStatus> checkStepPermission() async {
    debugPrint('[HealthDatasource] checkStepPermission() 開始');
    try {
      // Android: Health Connect が利用できるか先にチェック
      if (Platform.isAndroid) {
        final hcStatus = await checkHealthConnectStatus();
        if (hcStatus != null) {
          debugPrint('[HealthDatasource] → Health Connect 問題: $hcStatus');
          return hcStatus;
        }
      }

      await configure();

      final types = [HealthDataType.STEPS];
      final permissions = [HealthDataAccess.READ];

      final hasPermissions = await _health.hasPermissions(
        types,
        permissions: permissions,
      );

      final result =
          interpretHasPermissions(hasPermissions, isIOS: Platform.isIOS);
      debugPrint('[HealthDatasource] checkStepPermission() → $result (hasPermissions=$hasPermissions)');
      return result;
    } catch (e, stackTrace) {
      debugPrint('[HealthDatasource] checkStepPermission() error: $e');
      debugPrint('[HealthDatasource] stackTrace: $stackTrace');
      return HealthPermissionStatus.error;
    }
  }

  /// 今日 0:00 〜 現在の歩数合計を取得
  /// 権限がない場合や取得失敗時は null を返す
  Future<int?> getTodayTotalSteps() async {
    debugPrint('[HealthDatasource] getTodayTotalSteps() 開始');
    try {
      await configure();

      final now = AppClock.now();
      final midnight = DateTime(now.year, now.month, now.day);

      final steps = await _health.getTotalStepsInInterval(midnight, now);
      debugPrint('[HealthDatasource] getTodayTotalSteps() → $steps 歩');
      return steps;
    } catch (e) {
      debugPrint('[HealthDatasource] getTodayTotalSteps() error: $e');
      return null;
    }
  }

  /// [start]〜[end] の歩数合計（歩数台帳の取り直し用。Phase 1b）。
  /// 取得に失敗したときは null（0 歩とは区別する）。データがない区間は 0。
  Future<int?> getTotalStepsInRange(DateTime start, DateTime end) async {
    try {
      await configure();
      final steps = await _health.getTotalStepsInInterval(start, end);
      debugPrint('[HealthDatasource] getTotalStepsInRange($start, $end) → $steps 歩');
      return steps;
    } catch (e) {
      debugPrint('[HealthDatasource] getTotalStepsInRange() error: $e');
      return null;
    }
  }

  // =============================================================
  // Health Connect ヘルパー (Android 専用)
  // =============================================================

  /// Health Connect を Google Play Store からインストール
  Future<bool> installHealthConnect() async {
    debugPrint('[HealthDatasource] installHealthConnect() 開始');
    try {
      final uri = Uri.parse(
        'https://play.google.com/store/apps/details?id=com.google.android.apps.healthdata',
      );
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      debugPrint('[HealthDatasource] installHealthConnect() → launched=$launched');
      return launched;
    } catch (e) {
      debugPrint('[HealthDatasource] installHealthConnect() error: $e');
      return false;
    }
  }

  /// Health Connect の設定画面を開く
  ///
  /// 1. MethodChannel で Health Connect 設定画面を直接起動
  /// 2. 失敗時は Play Store にフォールバック
  Future<bool> openHealthConnect() async {
    debugPrint('[HealthDatasource] openHealthConnect() 開始');

    // Android: MethodChannel で設定画面を直接起動
    if (Platform.isAndroid) {
      try {
        final result = await _channel.invokeMethod<bool>('openHealthConnectSettings');
        debugPrint('[HealthDatasource] openHealthConnectSettings() → $result');
        if (result == true) return true;
      } catch (e) {
        debugPrint('[HealthDatasource] MethodChannel 呼び出し失敗: $e');
      }
    }

    // フォールバック: Play Store を開く
    try {
      debugPrint('[HealthDatasource] Play Store フォールバック');
      final launched = await launchUrl(
        Uri.parse('https://play.google.com/store/apps/details?id=com.google.android.apps.healthdata'),
        mode: LaunchMode.externalApplication,
      );
      debugPrint('[HealthDatasource] openHealthConnect() Play Store → launched=$launched');
      return launched;
    } catch (e) {
      debugPrint('[HealthDatasource] openHealthConnect() error: $e');
      return false;
    }
  }

  /// アプリ設定画面を開く (permanentlyDenied 時に使用)
  Future<bool> openAppSettingsPage() async {
    debugPrint('[HealthDatasource] openAppSettingsPage() 開始');
    try {
      final result = await openAppSettings();
      debugPrint('[HealthDatasource] openAppSettingsPage() → $result');
      return result;
    } catch (e) {
      debugPrint('[HealthDatasource] openAppSettingsPage() error: $e');
      return false;
    }
  }
}
