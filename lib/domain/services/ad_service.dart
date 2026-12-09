import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import '../../core/config/ad_config.dart';
import 'rewarded_reward_flow.dart';

export 'rewarded_reward_flow.dart' show RewardedAdOutcome;

/// 広告サービス
///
/// バナー広告とリワード広告の読み込み・表示を管理する。
/// AdConfig.adsEnabled == false のときは何もしない。
class AdService {
  BannerAd? _bannerAd;
  bool _isBannerLoaded = false;
  RewardedAd? _rewardedAd;
  bool _isLoadingRewarded = false;

  /// バナー広告が読み込み済みか
  bool get isBannerLoaded => _isBannerLoaded;

  /// バナー広告インスタンス
  BannerAd? get bannerAd => _bannerAd;

  // ─── Banner ───

  /// バナー広告を読み込む
  void loadBanner() {
    if (!AdConfig.adsEnabled) return;

    _bannerAd = BannerAd(
      adUnitId: AdConfig.bannerAdUnitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          _isBannerLoaded = true;
          _onBannerStateChanged?.call();
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('Banner ad failed to load: $error');
          ad.dispose();
          _bannerAd = null;
          _isBannerLoaded = false;
          _onBannerStateChanged?.call();
        },
      ),
    )..load();
  }

  /// バナー読み込み結果コールバック (成功/失敗両方で呼ばれる)
  VoidCallback? _onBannerStateChanged;
  set onBannerStateChanged(VoidCallback? callback) {
    _onBannerStateChanged = callback;
  }

  /// 後方互換: 旧 setter 名
  set onBannerLoaded(VoidCallback? callback) {
    _onBannerStateChanged = callback;
  }

  // ─── Rewarded ───

  /// リワード広告の最大再試行回数
  static const _maxRetry = 1;

  /// リワード広告を読み込む
  ///
  /// 失敗時は 3 秒後に1回だけ自動再試行する。
  void loadRewarded({int retryCount = 0}) {
    if (!AdConfig.adsEnabled) return;
    if (_isLoadingRewarded) return; // 多重呼び出し防止
    _isLoadingRewarded = true;

    RewardedAd.load(
      adUnitId: AdConfig.rewardAdUnitId,
      request: const AdRequest(),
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
  Future<RewardedAdOutcome> showRewarded({VoidCallback? onLateReward}) {
    final ad = _rewardedAd;
    if (ad == null) {
      debugPrint('Rewarded ad not loaded yet');
      return Future.value(RewardedAdOutcome.notReady);
    }
    _rewardedAd = null; // 同じ広告を二度表示しない

    final session = RewardedAdSession(onLateReward: onLateReward);
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        loadRewarded(); // 次の広告を事前読み込み
        session.onDismissed();
      },
      onAdFailedToShowFullScreenContent: (ad, error) {
        debugPrint('Rewarded ad failed to show: $error');
        ad.dispose();
        loadRewarded();
        session.onFailedToShow();
      },
    );

    ad.show(onUserEarnedReward: (ad, reward) => session.onEarned());
    return session.result;
  }

  /// リワード広告が表示可能か
  bool get isRewardedReady => _rewardedAd != null;

  /// リワード広告を読み込み中か
  bool get isRewardedLoading => _isLoadingRewarded;

  /// リソース解放
  void dispose() {
    _bannerAd?.dispose();
    _rewardedAd?.dispose();
  }
}
