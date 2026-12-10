import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../core/clock.dart';
import '../../core/config/ad_config.dart';
import 'ad_policy.dart';
import 'ads_bootstrap_service.dart';
import 'interstitial_controller.dart';

/// インタースティシャルの読み込み・期限・表示・失敗時の再読み込み（広告 SDK）。
///
/// - 事前に読み込んでおき、ないときは出さない（画面の切り替えを待たせない）。
/// - 読み込みから [AdPolicyConfig.adExpiry] たったら捨てて読み直す。
/// - 読み込みに失敗したら間を空けて再読み込み（1 回の起動で回数まで）。
class InterstitialAdManager implements InterstitialShower {
  InterstitialAdManager(this.adUnitId, {this.config = AdPolicyConfig.standard});

  final String adUnitId;
  final AdPolicyConfig config;

  InterstitialAd? _ad;
  DateTime? _loadedAt;
  bool _loading = false;
  int _retries = 0;
  Timer? _retryTimer;

  @override
  bool get isReady {
    final at = _loadedAt;
    if (_ad == null || at == null) return false;
    if (AppClock.now().difference(at) >= config.adExpiry) {
      _discard();
      load();
      return false;
    }
    return true;
  }

  void load() {
    // 同意の確認・SDK の初期化の前は要求しない（canRequestAds）
    if (!AdsBootstrapService.isInitialized) return;
    if (_loading || _ad != null) return;
    _loading = true;
    InterstitialAd.load(
      adUnitId: adUnitId,
      request: AdConfig.request,
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _loading = false;
          _ad = ad;
          _loadedAt = AppClock.now();
          _retries = 0;
        },
        onAdFailedToLoad: (error) {
          _loading = false;
          debugPrint('[Interstitial] 読み込みに失敗: $error');
          if (_retries < config.retryBackoff.length) {
            final wait = config.retryBackoff[_retries++];
            _retryTimer?.cancel();
            _retryTimer = Timer(wait, load);
          }
        },
      ),
    );
  }

  @override
  Future<FullScreenShowResult> show({required VoidCallback onShowed}) {
    final ad = _ad;
    if (ad == null || !isReady) {
      return Future.value(FullScreenShowResult.notReady);
    }
    _ad = null;
    _loadedAt = null;
    final done = Completer<FullScreenShowResult>();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) => onShowed(),
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        load();
        if (!done.isCompleted) done.complete(FullScreenShowResult.dismissed);
      },
      onAdFailedToShowFullScreenContent: (ad, error) {
        debugPrint('[Interstitial] 表示に失敗: $error');
        ad.dispose();
        load();
        if (!done.isCompleted) done.complete(FullScreenShowResult.failed);
      },
    );
    ad.show();
    return done.future;
  }

  /// 読み込み済みの広告を捨てる（同意を変えたとき）
  void discard() {
    _retryTimer?.cancel();
    _retries = 0;
    _discard();
  }

  void _discard() {
    _ad?.dispose();
    _ad = null;
    _loadedAt = null;
  }

  void dispose() {
    _retryTimer?.cancel();
    _discard();
  }
}
