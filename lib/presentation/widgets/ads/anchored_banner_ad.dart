import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../../core/config/ad_config.dart';

/// 画面の下に固定するアンカー型アダプティブバナー（Phase 1b-Ads）。
///
/// - 画面の幅に合わせた大きさを SDK から取得して読み込む。
/// - 下の安全領域（ホームインジケーター等）の上に置く。
/// - 上の内容との間に余白と区切り線を入れ、ボタンの押し間違いを防ぐ。
/// - 読み込むまで・失敗したときは**何も表示せず場所も取らない**（空白の枠を出さない）。
/// - この部品が画面から外れるときに広告を破棄する。
class AnchoredBannerAd extends StatefulWidget {
  const AnchoredBannerAd({super.key, required this.enabled});

  /// 広告を要求してよいか（同意の確認と SDK の初期化の後）
  final bool enabled;

  /// 上の内容との間の余白（押し間違いの防止）
  static const gap = 8.0;

  @override
  State<AnchoredBannerAd> createState() => _AnchoredBannerAdState();
}

class _AnchoredBannerAdState extends State<AnchoredBannerAd> {
  BannerAd? _ad;
  bool _loaded = false;
  int? _requestedWidth;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadIfNeeded();
  }

  @override
  void didUpdateWidget(AnchoredBannerAd oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      // 他の画面に隠れた・広告を要求できなくなった → 破棄（戻ったら読み直す）
      _ad?.dispose();
      _ad = null;
      _loaded = false;
      _requestedWidth = null;
      return;
    }
    _loadIfNeeded();
  }

  Future<void> _loadIfNeeded() async {
    if (!widget.enabled || !AdConfig.adsEnabled) return;
    final width = MediaQuery.sizeOf(context).width.truncate();
    if (_requestedWidth == width) return; // 幅が変わった（回転）ときだけ読み直す
    _requestedWidth = width;
    final size = await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(
      width,
    );
    if (!mounted || size == null) return;
    _ad?.dispose();
    setState(() {
      _ad = null;
      _loaded = false;
    });
    final ad = BannerAd(
      adUnitId: AdConfig.bannerAdUnitId,
      size: size,
      request: AdConfig.request,
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          if (!mounted) {
            ad.dispose();
            return;
          }
          setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('[Banner] 読み込みに失敗: $error');
          ad.dispose();
          if (!mounted) return;
          setState(() {
            _ad = null;
            _loaded = false;
          });
        },
      ),
    );
    _ad = ad;
    await ad.load();
  }

  @override
  void dispose() {
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _ad;
    if (!_loaded || ad == null) return const SizedBox.shrink();
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(height: 1),
            const SizedBox(height: AnchoredBannerAd.gap),
            SizedBox(
              width: ad.size.width.toDouble(),
              height: ad.size.height.toDouble(),
              child: AdWidget(ad: ad),
            ),
          ],
        ),
      ),
    );
  }
}
