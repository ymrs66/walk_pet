import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'day_background.dart';

/// ホームの背景の絵（種族ごと。Phase 5-4）
///
/// assets/home_final/manifest.json（tool/pet_art.py home が書く）から読む。
/// 絵のない種族は、これまでの時間帯の背景（[DayBackground]）のまま。
class HomeScene {
  const HomeScene({
    required this.path,
    required this.aspect,
    required this.top,
    required this.bottom,
    required this.ground,
  });

  final String path;

  /// 横 ÷ 縦
  final double aspect;

  /// 絵の上の端・下の端の色（画面の残りを、この色でつなぐ）
  final Color top;
  final Color bottom;

  /// ペットの足もとを置く高さ（絵の上から 0〜1）
  final double ground;

  static const dir = 'assets/home_final/';

  static Map<String, HomeScene> parse(String json) {
    final m = jsonDecode(json) as Map<String, dynamic>;
    final out = <String, HomeScene>{};
    for (final e in (m['scenes'] as List? ?? const [])) {
      final s = e as Map<String, dynamic>;
      final w = (s['width'] as num?)?.toDouble() ?? 0;
      final h = (s['height'] as num?)?.toDouble() ?? 0;
      final top = _color(s['top']), bottom = _color(s['bottom']);
      if (w <= 0 || h <= 0 || top == null || bottom == null) continue;
      out[s['species'] as String] = HomeScene(
        path: '$dir${s['file']}',
        aspect: w / h,
        top: top,
        bottom: bottom,
        ground: ((s['ground'] as num?)?.toDouble() ?? 0.68).clamp(0.3, 0.95),
      );
    }
    return out;
  }

  static Color? _color(Object? v) {
    if (v is! String || !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(v)) return null;
    return Color(0xFF000000 | int.parse(v.substring(1), radix: 16));
  }

  /// 絵がなければ空（これまでの背景のまま）
  static Future<Map<String, HomeScene>> load(AssetBundle bundle) async {
    try {
      return parse(await bundle.loadString('${dir}manifest.json'));
    } catch (_) {
      return const {};
    }
  }
}

final homeScenesProvider = FutureProvider<Map<String, HomeScene>>(
  (ref) => HomeScene.load(rootBundle),
);

/// ホームの背景：種族の絵があれば絵、なければ時間帯の背景。
///
/// 絵は横長なので、横幅に合わせて（少し大きめに）置き、ペットの足もと [feetY] が
/// 絵の地面（[HomeScene.ground]）に来るように上下をずらす。絵の外は端の色でつなぐ。
/// 時間帯は、色を重ねて表す（夜は暗く）。
class HomeBackground extends ConsumerWidget {
  const HomeBackground({
    super.key,
    required this.speciesId,
    required this.phase,
    this.feetY,
  });

  final String speciesId;
  final DayPhase phase;

  /// ペットの足もとの高さ（この背景の上から。わからなければ真ん中あたり）
  final double? feetY;

  /// 絵の横幅（画面の幅に対して）。左右の飾りが残るくらいに少しだけ大きく
  static const zoom = 1.25;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scene = ref.watch(homeScenesProvider).valueOrNull?[speciesId];
    if (scene == null) return DayBackground(phase: phase);
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth * zoom;
        final h = w / scene.aspect;
        final feet = feetY ?? box.maxHeight * 0.5;
        final top = feet - h * scene.ground;
        return Stack(
          fit: StackFit.expand,
          children: [
            // 絵の外（上は空・下は地面の色）
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [scene.top, scene.top, scene.bottom, scene.bottom],
                  stops: [
                    0,
                    (top / box.maxHeight).clamp(0.0, 1.0),
                    ((top + h) / box.maxHeight).clamp(0.0, 1.0),
                    1,
                  ],
                ),
              ),
            ),
            Positioned(
              left: (box.maxWidth - w) / 2,
              top: top,
              width: w,
              height: h,
              // 上下の端は、なじむように少しぼかす
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (r) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                  stops: [0, 0.1, 0.94, 1],
                ).createShader(r),
                child: Image.asset(
                  scene.path,
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
            if (_tint(phase) case final c?) ColoredBox(color: c),
          ],
        );
      },
    );
  }

  /// 時間帯の色（昼はそのまま）
  static Color? _tint(DayPhase p) => switch (p) {
    DayPhase.morning => const Color(0x1FFFD9A8),
    DayPhase.day => null,
    DayPhase.evening => const Color(0x40FF8A5C),
    DayPhase.night => const Color(0xA61A2050),
  };
}
