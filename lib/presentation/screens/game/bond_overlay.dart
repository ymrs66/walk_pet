import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../domain/pets/bond.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../widgets/pet2/pet_sprite.dart';

/// 「最高の相棒」の演出が出ている間（全画面広告・発見のお知らせを出さない）
final bondShowing = ValueNotifier<bool>(false);

/// なかよし度が初めて最大になった演出（Phase 6-3c。ペットごとに 1 回だけ）。タップで閉じる
Future<void> showBondMax(BuildContext context, PetGrowth pet) async {
  bondShowing.value = true;
  try {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 250),
        pageBuilder: (_, _, _) => _BondView(pet: pet),
        transitionsBuilder: (_, a, _, child) =>
            FadeTransition(opacity: a, child: child),
      ),
    );
  } finally {
    bondShowing.value = false;
  }
}

class _BondView extends StatefulWidget {
  const _BondView({required this.pet});
  final PetGrowth pet;

  @override
  State<_BondView> createState() => _BondViewState();
}

class _BondViewState extends State<_BondView>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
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
    final box = MediaQuery.sizeOf(context);
    final size = math.min(box.width * 0.55, box.height * 0.32);
    final sprite = PetSprite(
      speciesId: p.speciesId,
      stage: p.stage,
      branch: p.branch,
      expression: PetExpression.delighted,
      form: p.form,
      size: size,
      showBadge: false,
    );
    return GestureDetector(
      key: const Key('bond-max'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_c.isCompleted) Navigator.of(context).pop();
      },
      child: Material(
        color: const Color(0xFF5B2A3C).withValues(alpha: 0.88),
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value;
            final hop = math.sin(t * math.pi * 4).abs() * (1 - t) * 0.16;
            return Stack(
              fit: StackFit.expand,
              children: [
                // のぼっていくハート
                for (var i = 0; i < 14; i++)
                  Positioned(
                    left: box.width * ((i * 37 % 100) / 100),
                    bottom: box.height * ((i * 23 % 60) / 100 + 0.45 * t) - 20,
                    child: Opacity(
                      opacity: (0.3 + 0.5 * math.sin(t * math.pi)).clamp(
                        0.0,
                        1.0,
                      ),
                      child: Text(
                        '♥',
                        style: TextStyle(
                          fontSize: 16.0 + (i % 4) * 8,
                          color: i.isEven
                              ? const Color(0xFFFF9DB8)
                              : const Color(0xFFFFD36E),
                        ),
                      ),
                    ),
                  ),
                SafeArea(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Transform.translate(
                            offset: Offset(0, -hop * size),
                            child: sprite,
                          ),
                          const SizedBox(height: 18),
                          Text(
                            '${p.name}と\n「${BondLevel.partner.label}」に なった！',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '「${BondLines.max(p.speciesId)}」',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xFFFFE3EA),
                              fontSize: 16,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '${p.name}が島を探索すると、\n素材が 見つかりやすくなるよ'
                            '（${BondLevel.times(BondLevel.partner.findTimes)}）',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white70,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'タップしてとじる',
                            style: TextStyle(
                              color: Colors.white.withValues(
                                alpha: t >= 1 ? 0.7 : 0,
                              ),
                            ),
                          ),
                        ],
                      ),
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
