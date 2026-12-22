import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../domain/pets/growth.dart';
import '../../../domain/pets/species.dart';
import '../../widgets/pet2/pet_sprite.dart';

/// 進化の演出が出ている間（全画面広告を出さない。報告書73）
final evolutionShowing = ValueNotifier<bool>(false);

/// 進化の演出（光 → 前のすがたが光に包まれる → 新しいすがた）。タップで閉じる。
/// 一度に 2 段階以上 育ったとき（はじめての日にたくさん歩いたなど）は、1 段階ずつ見せる。
Future<void> showEvolution(
  BuildContext context, {
  required PetGrowth pet,
  required GrowthStage from,
  void Function(GrowthStage from)? onStep,
}) async {
  evolutionShowing.value = true;
  try {
    for (var i = from.index; i < pet.stage.index; i++) {
      if (!context.mounted) return;
      final before = GrowthStage.values[i];
      onStep?.call(before);
      await Navigator.of(context).push(
        PageRouteBuilder<void>(
          opaque: false,
          barrierDismissible: false,
          transitionDuration: const Duration(milliseconds: 250),
          pageBuilder: (_, _, _) => _EvolutionView(
            pet: pet,
            from: before,
            to: GrowthStage.values[i + 1],
          ),
          transitionsBuilder: (_, a, _, child) =>
              FadeTransition(opacity: a, child: child),
        ),
      );
    }
  } finally {
    evolutionShowing.value = false;
  }
}

class _EvolutionView extends StatefulWidget {
  const _EvolutionView({
    required this.pet,
    required this.from,
    required this.to,
  });
  final PetGrowth pet;
  final GrowthStage from;
  final GrowthStage to;

  @override
  State<_EvolutionView> createState() => _EvolutionViewState();
}

class _EvolutionViewState extends State<_EvolutionView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.of(context).disableAnimations) {
        _c.value = 1; // 動きを減らす設定：結果だけ見せる
      } else {
        _c.forward();
      }
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.pet;
    final species = SpeciesCatalog.byId(p.speciesId);
    final before = species.formName(widget.from, p.branch);
    final after = species.formName(widget.to, p.branch);
    final size = math.min(MediaQuery.of(context).size.width * 0.6, 260.0);
    return GestureDetector(
      onTap: () {
        if (_c.isCompleted) Navigator.of(context).pop();
      },
      child: Material(
        color: Colors.black.withValues(alpha: 0.78),
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value;
            // 0〜0.45：前のすがたが白く光る・ゆれる / 0.45〜0.6：光 / 0.6〜：新しいすがた
            final glow = t < 0.45
                ? t / 0.45
                : t < 0.6
                ? 1.0
                : 1 - (t - 0.6) / 0.4;
            final showNew = t >= 0.52;
            final shake = t < 0.45 ? math.sin(t * 60) * 4 * t : 0.0;
            final scale = showNew
                ? 0.85 +
                      0.15 *
                          Curves.elasticOut.transform(
                            ((t - 0.52) / 0.48).clamp(0, 1),
                          )
                : 1.0;
            return Stack(
              alignment: Alignment.center,
              children: [
                // 光の筋
                for (var i = 0; i < 12; i++)
                  Transform.rotate(
                    angle: i * math.pi / 6 + t * 1.2,
                    child: Container(
                      width: 6,
                      height: size * 2.4 * glow,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            const Color(
                              0xFFFFF3B0,
                            ).withValues(alpha: 0.7 * glow),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                Transform.translate(
                  offset: Offset(shake, 0),
                  child: Transform.scale(
                    scale: scale,
                    child: ColorFiltered(
                      colorFilter: ColorFilter.mode(
                        Colors.white.withValues(
                          alpha: (glow * 0.95).clamp(0, 1),
                        ),
                        BlendMode.srcATop,
                      ),
                      child: PetSprite(
                        speciesId: p.speciesId,
                        stage: showNew ? widget.to : widget.from,
                        branch: p.branch,
                        size: size,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: MediaQuery.of(context).size.height * 0.16,
                  left: 24,
                  right: 24,
                  child: Opacity(
                    opacity: showNew ? ((t - 0.6) / 0.2).clamp(0, 1) : 0,
                    child: Column(
                      children: [
                        Text(
                          widget.from == GrowthStage.egg
                              ? '${p.name}が うまれたよ！\n$after'
                              : '${p.name}は$beforeから\n$afterに進化した！',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'タップしてとじる',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
