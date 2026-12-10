import 'dart:io';

import 'package:flutter/foundation.dart';

import '../config/debug_config.dart';

/// 広告ID設定
///
/// iOS: 本番ID / Android: 本番ID
///
/// 実機検証・TestFlight 用には Google 公式のテスト広告ユニットIDを使う。
/// - Debug / Profile ビルド：常にテスト広告
/// - Release ビルド：`--dart-define=USE_TEST_ADS=true` を付けたときだけテスト広告
///   （例：`flutter build ipa --dart-define=USE_TEST_ADS=true`）
/// 何も付けない Release ビルド（ストア提出用）は従来どおり本番ID。
class AdConfig {
  /// 広告を有効にするか
  /// debugMode時は無効にする
  static bool get adsEnabled => !DebugConfig.debugMode;

  /// ビルド時の指定（`--dart-define=USE_TEST_ADS=true`）
  static const bool _useTestAdsDefine = bool.fromEnvironment('USE_TEST_ADS');

  /// テスト広告を使うか（本番広告への無効なトラフィックを防ぐ）
  static bool get useTestAds => _useTestAdsDefine || !kReleaseMode;

  // ----- iOS 本番ID -----
  static const String _iosBannerAdUnitId =
      'ca-app-pub-7942729921826461/8037537268';
  static const String _iosRewardAdUnitId =
      'ca-app-pub-7942729921826461/1336397545';

  // ----- Android 本番ID -----
  static const String _androidBannerAdUnitId =
      'ca-app-pub-7942729921826461/2943738047';
  static const String _androidRewardAdUnitId =
      'ca-app-pub-7942729921826461/1712761860';

  // ----- Google 公式テストID -----
  // https://developers.google.com/admob/ios/test-ads
  // https://developers.google.com/admob/android/test-ads
  static const String _iosTestBannerAdUnitId =
      'ca-app-pub-3940256099942544/2934735716';
  static const String _iosTestRewardAdUnitId =
      'ca-app-pub-3940256099942544/1712485313';
  static const String _androidTestBannerAdUnitId =
      'ca-app-pub-3940256099942544/6300978111';
  static const String _androidTestRewardAdUnitId =
      'ca-app-pub-3940256099942544/5224354917';

  /// バナー広告ユニットID (プラットフォーム別)
  static String get bannerAdUnitId {
    if (useTestAds) {
      return Platform.isIOS ? _iosTestBannerAdUnitId : _androidTestBannerAdUnitId;
    }
    return Platform.isIOS ? _iosBannerAdUnitId : _androidBannerAdUnitId;
  }

  /// リワード広告ユニットID (プラットフォーム別)
  static String get rewardAdUnitId {
    if (useTestAds) {
      return Platform.isIOS ? _iosTestRewardAdUnitId : _androidTestRewardAdUnitId;
    }
    return Platform.isIOS ? _iosRewardAdUnitId : _androidRewardAdUnitId;
  }
}
