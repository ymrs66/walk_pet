import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import '../../core/config/ad_config.dart';
import 'ad_reward_controller.dart';
import 'ads_bootstrap_service.dart';
import 'rewarded_reward_flow.dart';

export 'rewarded_reward_flow.dart' show RewardedAdOutcome;

/// 広告サービス
///
/// リワード広告の読み込み・表示を管理する（バナーは `AnchoredBannerAd`、
/// インタースティシャルは `InterstitialAdManager`）。
/// AdConfig.adsEnabled == false のときは何もしない。
class AdService implements RewardedShower {
  RewardedAd? _rewardedAd;
  bool _isLoadingRewarded = false;

  // ─── Rewarded ───

  /// リワード広告の最大再試行回数
  static const _maxRetry = 1;

  /// リワード広告を読み込む
  ///
  /// 失敗時は 3 秒後に1回だけ自動再試行する。
  @override
  void loadRewarded({int retryCount = 0}) {
    // 同意の確認・SDK の初期化の前は要求しない（canRequestAds）
    if (!AdConfig.adsEnabled || !AdsBootstrapService.isInitialized) return;
    if (_isLoadingRewarded) return; // 多重呼び出し防止
    _isLoadingRewarded = true;

    RewardedAd.load(
      adUnitId: AdConfig.rewardAdUnitId,
      request: AdConfig.request,
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
          _rewardedAd = ad;
          _isLoadingRewarded = false;
          debugPrint('[AdService] Rewarded ad loaded');
        },
        onAdFailedToLoad: (error) {
          debugPrint('Rewarded ad failed to load: $error');
          _rewardedAd = null;
          _isLoadingRewarded = false;

          // 自動再試行 (1回のみ、3秒後)
          if (retryCount < _maxRetry) {
            debugPrint(
              '[AdService] Rewarded ad retry in 3s '
              '(attempt ${retryCount + 1}/$_maxRetry)',
            );
            Future.delayed(const Duration(seconds: 3), () {
              loadRewarded(retryCount: retryCount + 1);
            });
          }
        },
      ),
    );
  }

  /// リワード広告を表示し、結果を返す（Phase 1a 手順12）
  ///
  /// 報酬を渡してよいのは [RewardedAdOutcome.earned]（最後まで見た）のときだけ。
  /// 通知の順番は SDK で決まっていないため、判定は [RewardedAdSession] に任せる。
  /// 「途中で閉じた」と判断した後に報酬の通知が届いたときは [onLateReward] を1回だけ呼ぶ。
  ///
  /// [onShowed]・[onDismissed]・[onFailed] は広告の履歴（`ad_events`）と、
  /// 全画面広告を 1 つだけにする仕組み（`FullScreenAdGate`）に使う。
  @override
  Future<RewardedAdOutcome> showRewarded({
    VoidCallback? onLateReward,
    VoidCallback? onShowed,
    VoidCallback? onDismissed,
    VoidCallback? onFailed,
  }) {
    final ad = _rewardedAd;
    if (ad == null) {
      debugPrint('Rewarded ad not loaded yet');
      return Future.value(RewardedAdOutcome.notReady);
    }
    _rewardedAd = null; // 同じ広告を二度表示しない

    final session = RewardedAdSession(onLateReward: onLateReward);
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) => onShowed?.call(),
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        loadRewarded(); // 次の広告を事前読み込み
        onDismissed?.call();
        session.onDismissed();
      },
      onAdFailedToShowFullScreenContent: (ad, error) {
        debugPrint('Rewarded ad failed to show: $error');
        ad.dispose();
        loadRewarded();
        onFailed?.call();
        session.onFailedToShow();
      },
    );

    ad.show(onUserEarnedReward: (ad, reward) => session.onEarned());
    return session.result;
  }

  /// 読み込み済みの広告を捨てる（同意を変えたとき）
  @override
  void discardRewarded() {
    _rewardedAd?.dispose();
    _rewardedAd = null;
  }

  /// リワード広告が表示可能か
  bool get isRewardedReady => _rewardedAd != null;

  /// リワード広告を読み込み中か
  bool get isRewardedLoading => _isLoadingRewarded;

  /// リソース解放
  void dispose() {
    _rewardedAd?.dispose();
  }
}
