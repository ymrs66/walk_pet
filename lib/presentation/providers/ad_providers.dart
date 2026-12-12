import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/ad_config.dart';
import '../../core/config/build_flags.dart';
import '../../data/db/dev_sandbox.dart';
import '../../domain/services/ad_policy.dart';
import '../../domain/services/ad_reward_controller.dart';
import '../../domain/services/ad_service.dart';
import '../../domain/services/interstitial_ad_manager.dart';
import '../../domain/services/interstitial_controller.dart';
import 'providers.dart';

/// 広告まわり（Phase 1b-Ads）。表示の条件・頻度は [AdPolicyConfig] の 1 か所で変える。
/// 健康データ（歩数など）はどれにも渡さない。

/// 全画面広告を同時に 1 つだけにする
final fullScreenAdGateProvider = Provider<FullScreenAdGate>(
  (ref) => FullScreenAdGate(),
);

/// アプリの使い方（インストール日・開いた回数・今回の利用・対象の操作）
final adUsageTrackerProvider = Provider<AdUsageTracker>((ref) {
  final tracker = AdUsageTracker(ref.watch(sharedPreferencesProvider));
  // 広告を見ている時間は、操作時間に入れない
  final showing = ref.watch(fullScreenAdGateProvider).showing;
  showing.addListener(tracker.stopPlay);
  ref.onDispose(() => showing.removeListener(tracker.stopPlay));
  return tracker;
});

/// リワード広告の読み込み・表示（ホームともちもので 1 つを共有）
final rewardedShowerProvider = Provider<RewardedShower>((ref) {
  final service = AdService();
  ref.onDispose(service.dispose);
  return service;
});

/// 動画で特殊アイテムをもらえるか（Phase 4k）。
/// **ストアのポリシーの確認と公開の判断が終わるまで、開発用データ ＋ テスト広告だけ**。
/// 本番ビルドでは `BuildFlags.devTools` が false なので、どの条件でも使えない
final specialAdRewardsEnabledProvider = Provider<bool>(
  (ref) =>
      BuildFlags.devTools &&
      DevSandbox.active.value &&
      AdConfig.adsEnabled &&
      AdConfig.useTestAds,
);

/// 「動画を見て食材をもらう」（1 日の上限はホームともちもので共有）
final adRewardControllerProvider = Provider<AdRewardController>(
  (ref) => AdRewardController(
    store: ref.watch(gameStoreProvider),
    gate: ref.watch(fullScreenAdGateProvider),
    shower: ref.watch(rewardedShowerProvider),
    remaining: () => ref.read(adRewardsRemainingProvider),
    specialItemsAllowed: () => ref.read(specialAdRewardsEnabledProvider),
  ),
);

/// インタースティシャルの読み込み・表示。広告を使わない・本番 ID が未設定なら null
final interstitialShowerProvider = Provider<InterstitialShower?>((ref) {
  if (!AdConfig.adsEnabled) return null;
  final id = AdConfig.interstitialAdUnitId;
  if (id == null) return null;
  final manager = InterstitialAdManager(id);
  ref.onDispose(manager.dispose);
  return manager;
});

/// 同意を変えた後：読み込み済みの広告（前の同意で要求したもの）を捨て、
/// 広告を要求してよければ読み直す（バナーは画面が読み直す）
void refreshAdsAfterConsentChange(
  RewardedShower rewarded,
  InterstitialShower? interstitial,
  bool allowed,
) {
  rewarded.discardRewarded();
  if (interstitial is InterstitialAdManager) interstitial.discard();
  if (!allowed) return;
  rewarded.loadRewarded();
  if (interstitial is InterstitialAdManager) interstitial.load();
}

/// インタースティシャルの表示候補を試すスイッチ（開発メニュー。最初はオフ・保存しない）
final interstitialTrialSwitchProvider = StateProvider<bool>((ref) => false);

/// 候補（[InterstitialCandidate]）で動かすか。特殊アイテムの広告と同じ条件：
/// 開発機能のあるビルド ＋ 開発用データ ＋ テスト広告のときだけ
final interstitialTrialProvider = Provider<bool>(
  (ref) =>
      ref.watch(interstitialTrialSwitchProvider) &&
      ref.watch(specialAdRewardsEnabledProvider),
);

/// 候補の直近の結果（開発メニューに出す）
final interstitialTrialResultProvider = StateProvider<String?>((ref) => null);

final interstitialControllerProvider = Provider<InterstitialController>(
  (ref) => InterstitialController(
    store: ref.watch(gameStoreProvider),
    tracker: ref.watch(adUsageTrackerProvider),
    gate: ref.watch(fullScreenAdGateProvider),
    shower: ref.watch(interstitialShowerProvider),
  ),
);
