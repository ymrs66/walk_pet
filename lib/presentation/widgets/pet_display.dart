import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../data/models/pet.dart';
import '../../data/models/pet_emotion.dart';
import '../../core/pet_stage_config.dart';
import '../../core/pet_asset_resolver.dart';

/// ペットの表示を担当するウィジェット
///
/// stage × emotion で画像を切り替える。
/// フォールバック: emotion画像 → normal画像 → 絵文字
class PetDisplay extends StatelessWidget {
  final Pet pet;
  final PetEmotion emotion;
  final double size;

  const PetDisplay({
    super.key,
    required this.pet,
    this.emotion = PetEmotion.normal,
    this.size = 80,
  });

  @override
  Widget build(BuildContext context) {
    if (pet.isTransformed) {
      // 変身フォーム: form × emotion で画像を解決
      final formEmotionPath =
          PetAssetResolver.formAssetPath(pet.form, emotion);
      final formNormalPath =
          PetAssetResolver.formNormalAssetPath(pet.form);

      return _AssetWithFallback(
        primaryPath: formEmotionPath,
        fallbackPath:
            formEmotionPath != formNormalPath ? formNormalPath : null,
        fallbackEmoji: pet.formEmoji,
        size: size,
      );
    }

    // 通常ペット: stage × emotion で画像を解決 (既存)
    final emotionPath = PetAssetResolver.assetPath(pet.stage, emotion);
    final normalPath = PetAssetResolver.normalAssetPath(pet.stage);

    return _AssetWithFallback(
      primaryPath: emotionPath,
      fallbackPath: emotionPath != normalPath ? normalPath : null,
      fallbackEmoji: PetStageConfig.forStage(pet.stage).emoji,
      size: size,
    );
  }
}

/// 画像を読み込むときの幅（ピクセル）。表示の大きさ × 画面の密度。元画像の 512px が上限。
@visibleForTesting
int decodeSizeFor(double size, double devicePixelRatio) =>
    (size * devicePixelRatio).ceil().clamp(1, 512);

/// アセット画像をフォールバック付きで表示
class _AssetWithFallback extends StatefulWidget {
  final String primaryPath;
  final String? fallbackPath;
  final String fallbackEmoji;
  final double size;

  const _AssetWithFallback({
    required this.primaryPath,
    this.fallbackPath,
    required this.fallbackEmoji,
    required this.size,
  });

  @override
  State<_AssetWithFallback> createState() => _AssetWithFallbackState();
}

class _AssetWithFallbackState extends State<_AssetWithFallback> {
  bool _primaryFailed = false;
  bool _fallbackFailed = false;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _checkAsset();
  }

  @override
  void didUpdateWidget(_AssetWithFallback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.primaryPath != widget.primaryPath) {
      _primaryFailed = false;
      _fallbackFailed = false;
      _checked = false;
      _checkAsset();
    }
  }

  Future<void> _checkAsset() async {
    try {
      await rootBundle.load(widget.primaryPath);
      if (mounted) setState(() => _checked = true);
    } catch (_) {
      _primaryFailed = true;
      if (widget.fallbackPath != null) {
        try {
          await rootBundle.load(widget.fallbackPath!);
          if (mounted) setState(() => _checked = true);
        } catch (_) {
          _fallbackFailed = true;
          if (mounted) setState(() => _checked = true);
        }
      } else {
        _fallbackFailed = true;
        if (mounted) setState(() => _checked = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_checked) {
      // チェック中は絵文字をそのまま表示
      return Text(widget.fallbackEmoji,
          style: TextStyle(fontSize: widget.size));
    }

    // 表示する大きさに合わせて縮小して読み込む（メモリの節約。元の 512px より大きくはしない）
    final cacheSize = decodeSizeFor(
      widget.size,
      MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0,
    );

    if (!_primaryFailed) {
      return Image.asset(
        widget.primaryPath,
        width: widget.size,
        height: widget.size,
        cacheWidth: cacheSize,
        fit: BoxFit.contain,
      );
    }

    if (!_fallbackFailed && widget.fallbackPath != null) {
      return Image.asset(
        widget.fallbackPath!,
        width: widget.size,
        height: widget.size,
        cacheWidth: cacheSize,
        fit: BoxFit.contain,
      );
    }

    // 最終フォールバック: 絵文字
    return Text(widget.fallbackEmoji,
        style: TextStyle(fontSize: widget.size));
  }
}
