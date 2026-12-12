import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../config/build_flags.dart';
import '../config/debug_config.dart';

/// 広告の形式
enum AdFormat { banner, rewarded, interstitial }

/// 広告ID設定
///
/// iOS: 本番ID / Android: 本番ID
///
/// 実機検証・TestFlight 用には Google 公式のテスト広告ユニットIDを使う。
/// - Debug / Profile ビルド：常にテスト広告
/// - Release ビルド：`--dart-define=USE_TEST_ADS=true` または
///   `--dart-define=WALKPET_INTERNAL_TEST=true`（内部テスト版）を付けたときだけテスト広告
///   （例：`flutter build ipa --dart-define=USE_TEST_ADS=true`）
/// 何も付けない Release ビルド（ストア提出用）は従来どおり本番ID。
class AdConfig {
  /// 広告を有効にするか
  /// debugMode時は無効にする
  static bool get adsEnabled => !DebugConfig.debugMode;

  /// ビルド時の指定（`--dart-define=USE_TEST_ADS=true`）
  static const bool _useTestAdsDefine = bool.fromEnvironment('USE_TEST_ADS');

  /// テスト広告を使うか（本番広告への無効なトラフィックを防ぐ）
  /// 内部テスト版（[BuildFlags.internalTest]）は必ずテスト広告
  static bool get useTestAds => resolveTestAds(
    define: _useTestAdsDefine,
    internalTest: BuildFlags.internalTest,
    release: kReleaseMode,
  );

  /// テスト広告にする条件（1 つでも当てはまればテスト広告。本番広告は、何も付けない
  /// Release ビルドだけ）
  static bool resolveTestAds({
    required bool define,
    required bool internalTest,
    required bool release,
  }) => define || internalTest || !release;

  /// 登録済みテスト端末の ID（`--dart-define=AD_TEST_DEVICES=ID1,ID2`）。
  ///
  /// 本番 ID の配信を確かめるときに使う。登録した端末には、本番の広告ユニットでも
  /// 「テスト」の印が付いた広告が出る（印を確かめるまでタップしない。報告書 99）。
  /// 端末の ID はログに出る。**ソースやリポジトリには書かない**。何も付けなければ空
  static const String _testDevicesDefine = String.fromEnvironment(
    'AD_TEST_DEVICES',
  );

  static List<String> get testDeviceIds => parseTestDevices(_testDevicesDefine);

  static List<String> parseTestDevices(String value) => [
    for (final id in value.split(','))
      if (id.trim().isNotEmpty) id.trim(),
  ];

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

  // ----- インタースティシャル（Phase 1b-Ads）-----
  // 本番 ID は 2026-12-12 に設定（報告書 99）。空にすれば、本番ビルドではこの形式を出さない
  static const String _iosInterstitialAdUnitId =
      'ca-app-pub-7942729921826461/3155692971';
  static const String _androidInterstitialAdUnitId =
      'ca-app-pub-7942729921826461/9637340846';
  static const String _iosTestInterstitialAdUnitId =
      'ca-app-pub-3940256099942544/4411468910';
  static const String _androidTestInterstitialAdUnitId =
      'ca-app-pub-3940256099942544/1033173712';

  /// インタースティシャルの広告ユニットID。本番 ID が空なら null（その形式は出さない）
  static String? get interstitialAdUnitId => interstitialProductionId(
    unitId(AdFormat.interstitial, isIOS: Platform.isIOS, test: useTestAds),
  );

  /// 空なら null（テスト用に分けている）
  static String? interstitialProductionId(String id) => id.isEmpty ? null : id;

  /// 広告ユニットID を選ぶ**唯一の場所**（形式 × OS × テスト広告か）。
  /// 端末の OS・ビルドの種類に依存しないので、両 OS・両方のビルドの選び方をテストできる
  static String unitId(
    AdFormat format, {
    required bool isIOS,
    required bool test,
  }) {
    if (test) {
      return switch (format) {
        AdFormat.banner =>
          isIOS ? _iosTestBannerAdUnitId : _androidTestBannerAdUnitId,
        AdFormat.rewarded =>
          isIOS ? _iosTestRewardAdUnitId : _androidTestRewardAdUnitId,
        AdFormat.interstitial =>
          isIOS
              ? _iosTestInterstitialAdUnitId
              : _androidTestInterstitialAdUnitId,
      };
    }
    return switch (format) {
      AdFormat.banner => isIOS ? _iosBannerAdUnitId : _androidBannerAdUnitId,
      AdFormat.rewarded => isIOS ? _iosRewardAdUnitId : _androidRewardAdUnitId,
      AdFormat.interstitial =>
        isIOS ? _iosInterstitialAdUnitId : _androidInterstitialAdUnitId,
    };
  }

  /// 広告の内容の上限（報告書58 §7.3。初期値は G。公開前にストアの対象年齢と合わせて確認する）
  static final String maxAdContentRating = MaxAdContentRating.g;

  /// 広告の要求。**歩数などの健康データは入れない**（キーワード・URL も指定しない）
  static const AdRequest request = AdRequest();

  /// バナー広告ユニットID (プラットフォーム別)
  static String get bannerAdUnitId =>
      unitId(AdFormat.banner, isIOS: Platform.isIOS, test: useTestAds);

  /// リワード広告ユニットID (プラットフォーム別)
  static String get rewardAdUnitId =>
      unitId(AdFormat.rewarded, isIOS: Platform.isIOS, test: useTestAds);
}
