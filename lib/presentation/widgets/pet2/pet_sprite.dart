import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/species.dart';
import 'light_aura.dart';

/// 素材の一覧（manifest.json）。読み込み中・失敗のときは null（絵文字・図形で表示する）
final petAssetCatalogProvider = FutureProvider<PetAssetCatalog>(
  (ref) => PetAssetCatalog.load(rootBundle),
);

/// 種族・段階・分岐・表情から画像を出す（足元を下にそろえる）。
///
/// - 代わりの画像（別の段階）のときは「準備中」の印を付ける（[PetImageMatch.substitute]）
/// - 「ひかり」の専用の画像がなければ、おとなの画像に光の演出を重ねる（Phase 5）
/// - たまごは図形で描く（種族の色・模様）
/// - 一時変身中は変身の画像
class PetSprite extends ConsumerWidget {
  const PetSprite({
    super.key,
    required this.speciesId,
    required this.stage,
    required this.branch,
    this.expression = PetExpression.normal,
    this.form = 'normal',
    this.size = 200,
    this.showBadge = true,
    this.silhouette = false,
    this.animate = false,
    this.decodeWidth,
  });

  /// 小さく出すとき（ミニアイコン）：この幅（画素）で読みこむ。大きな絵をそのまま持たない

  final String speciesId;
  final GrowthStage stage;
  final String? branch;
  final PetExpression expression;
  final String form;
  final double size;
  final bool showBadge;

  /// 図鑑の未発見（影だけ）
  final bool silhouette;

  /// 「ひかり」の光を動かす（ホームなど、主役のときだけ。一覧では止める）
  final bool animate;
  final int? decodeWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assets = ref.watch(petAssetCatalogProvider);
    final catalog = assets.valueOrNull;
    final species = SpeciesCatalog.byId(speciesId);
    final img = catalog == null
        ? const PetImage.none()
        : form != 'normal'
        ? catalog.resolveForm(form, expression)
        : catalog.resolve(speciesId, stage, branch, expression);

    Widget child;
    if (img.path != null) {
      child = Image.asset(
        img.path!,
        // 表情の切り替えは前の絵を残してちらつきを防ぐ。別のペット・段階の絵は残さない
        key: ValueKey('$speciesId/${stage.name}/$branch/$form'),
        width: size,
        height: size,
        fit: BoxFit.contain,
        alignment: Alignment.bottomCenter,
        cacheWidth: decodeWidth,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) {
          // その表情の絵だけが読めないとき：同じすがたの ふつうの絵で出す
          final plain = form == 'normal'
              ? null
              : catalog?.resolveForm(form, PetExpression.normal).path;
          if (plain == null || plain == img.path) return _fallback(species);
          return Image.asset(
            plain,
            width: size,
            height: size,
            fit: BoxFit.contain,
            alignment: Alignment.bottomCenter,
            errorBuilder: (_, _, _) => _fallback(species),
          );
        },
      );
    } else if (form != 'normal' && assets.isLoading) {
      // 起動した直後、一覧を読み終わるまでの一瞬：絵文字を見せずに待つ（Ver.2.1）
      child = const SizedBox.shrink();
    } else {
      child = _fallback(species);
    }
    if (img.aura && !silhouette) {
      child = LightAura(size: size, animate: animate, child: child);
    }
    if (silhouette) {
      child = ColorFiltered(
        colorFilter: const ColorFilter.mode(Color(0xFF5B5F6B), BlendMode.srcIn),
        child: child,
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: child),
          if (showBadge && !silhouette && img.isSubstitute)
            Positioned(
              right: 0,
              top: size * 0.06,
              child: PreparingBadge(small: size < 120),
            ),
        ],
      ),
    );
  }

  Widget _fallback(SpeciesDef species) {
    if (stage == GrowthStage.egg && form == 'normal') {
      return Align(
        alignment: Alignment.bottomCenter,
        child: EggView(species: species, size: size * 0.62),
      );
    }
    final emoji = form != 'normal'
        ? DreamForm.all.firstWhere((f) => f.id == form).emoji
        : '🐾';
    return Center(
      child: Text(emoji, style: TextStyle(fontSize: size * 0.4)),
    );
  }
}

/// 「準備中」の印（代わりの画像・まだない進化先）
class PreparingBadge extends StatelessWidget {
  const PreparingBadge({super.key, this.small = false, this.label = '準備中'});
  final bool small;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(
      horizontal: small ? 4 : 8,
      vertical: small ? 1 : 3,
    ),
    decoration: BoxDecoration(
      color: const Color(0xEEFFF3C4),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0xFFE0B84E)),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: small ? 9 : 11,
        fontWeight: FontWeight.w700,
        color: const Color(0xFF8A6A10),
      ),
    ),
  );
}

/// たまご（画像がない種族は図形で描く）
class EggView extends StatelessWidget {
  const EggView({super.key, required this.species, required this.size});
  final SpeciesDef species;
  final double size;

  @override
  // 画像の素材と同じ置き方：足もとを下から 12%、高さは 3/4 ほど
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: Padding(
      padding: EdgeInsets.only(top: size * 0.14, bottom: size * 0.10),
      child: Center(
        child: CustomPaint(
          size: Size(size * 0.76 * 0.8, size * 0.76),
          painter: _EggPainter(
            species.eggColor,
            species.eggPattern,
            species.id,
          ),
        ),
      ),
    ),
  );
}

class _EggPainter extends CustomPainter {
  _EggPainter(this.color, this.pattern, this.seed);
  final Color color;
  final Color pattern;
  final String seed;

  Path _egg(Size s) {
    final w = s.width, h = s.height;
    return Path()
      ..moveTo(w / 2, 0)
      ..cubicTo(w * 0.95, 0, w, h * 0.55, w, h * 0.66)
      ..cubicTo(w, h * 0.9, w * 0.78, h, w / 2, h)
      ..cubicTo(w * 0.22, h, 0, h * 0.9, 0, h * 0.66)
      ..cubicTo(0, h * 0.55, w * 0.05, 0, w / 2, 0)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size s) {
    final egg = _egg(s);
    // 影
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(s.width / 2, s.height * 0.99),
        width: s.width * 0.9,
        height: s.height * 0.08,
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.12),
    );
    canvas.drawPath(egg, Paint()..color = color);
    canvas.save();
    canvas.clipPath(egg);
    final p = Paint()..color = pattern;
    final r = math.Random(seed.hashCode);
    for (var i = 0; i < 7; i++) {
      canvas.drawCircle(
        Offset(
          s.width * (0.15 + r.nextDouble() * 0.7),
          s.height * (0.15 + r.nextDouble() * 0.7),
        ),
        s.width * (0.06 + r.nextDouble() * 0.06),
        p,
      );
    }
    // ハイライト
    canvas.drawOval(
      Rect.fromLTWH(
        s.width * 0.2,
        s.height * 0.12,
        s.width * 0.22,
        s.height * 0.16,
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.55),
    );
    canvas.restore();
    canvas.drawPath(
      egg,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.5, s.width * 0.025)
        ..color = Color.lerp(color, Colors.brown, 0.45)!,
    );
  }

  @override
  bool shouldRepaint(_EggPainter old) =>
      old.color != color || old.pattern != pattern;
}
