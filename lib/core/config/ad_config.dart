import 'dart:io';

import '../config/debug_config.dart';

/// 広告ID設定
///
/// iOS: 本番ID / Android: 本番ID
class AdConfig {
  /// 広告を有効にするか
  /// debugMode時は無効にする
  static bool get adsEnabled => !DebugConfig.debugMode;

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

  /// バナー広告ユニットID (プラットフォーム別)
  static String get bannerAdUnitId =>
      Platform.isIOS ? _iosBannerAdUnitId : _androidBannerAdUnitId;

  /// リワード広告ユニットID (プラットフォーム別)
  static String get rewardAdUnitId =>
      Platform.isIOS ? _iosRewardAdUnitId : _androidRewardAdUnitId;
}
