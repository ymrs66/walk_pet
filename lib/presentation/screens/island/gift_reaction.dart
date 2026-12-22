import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/audio/audio_catalog.dart';
import '../../../domain/island/island.dart';
import '../../../domain/pets/gift_taste.dart';
import '../../../domain/pets/growth.dart';
import '../../providers/audio_providers.dart';
import '../../widgets/pet2/pet_sprite.dart';

/// プレゼントをもらった反応（Phase 6-3b）：好みに合わせた表情と、1 回だけの動き・記号。
/// 大好き＝2 回跳ねてハートたくさん／好き＝1 回／ふつう＝音符／いまひとつ＝首をかしげる
class GiftReaction extends StatelessWidget {
  const GiftReaction({
    super.key,
    required this.pet,
    required this.taste,
    this.size = 120,
  });
  final PetGrowth pet;
  final GiftTaste taste;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (symbol, count, color) = switch (taste) {
      GiftTaste.love => ('♥', 6, Colors.pinkAccent),
      GiftTaste.like => ('♥', 3, Colors.pinkAccent),
      GiftTaste.normal => ('♪', 2, const Color(0xFF6FB7E9)),
      GiftTaste.meh => ('？', 1, const Color(0xFF6FA8DC)),
    };
    final still = MediaQuery.of(context).disableAnimations;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: still ? 1 : 0, end: 1),
      duration: Duration(milliseconds: taste == GiftTaste.love ? 1800 : 1200),
      child: PetSprite(
        speciesId: pet.speciesId,
        stage: pet.stage,
        branch: pet.branch,
        form: pet.form,
        expression: taste.expression,
        size: size,
        showBadge: false,
      ),
      builder: (context, t, child) {
        final hop = switch (taste) {
          GiftTaste.love => math.sin(t * math.pi * 2).abs() * 0.14,
          GiftTaste.like => math.sin(t * math.pi) * 0.1,
          _ => 0.0,
        };
        final tilt = taste == GiftTaste.meh
            ? math.sin(t * math.pi) * 0.14
            : 0.0;
        final width = size * 1.5;
        return SizedBox(
          width: width,
          height: size * 1.2,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomCenter,
            children: [
              Transform.translate(
                offset: Offset(0, -hop * size),
                child: Transform.rotate(
                  angle: tilt,
                  alignment: Alignment.bottomCenter,
                  child: child,
                ),
              ),
              for (var i = 0; i < count; i++)
                Positioned(
                  left: width / 2 + (i - (count - 1) / 2) * size * 0.22 - 10,
                  bottom: size * (0.5 + 0.45 * t) + (i.isEven ? 0 : 8),
                  child: Opacity(
                    // 動きを減らす設定では、記号だけ残す
                    opacity: still ? 1 : (1 - t * t).clamp(0.0, 1.0),
                    child: Text(
                      symbol,
                      style: TextStyle(fontSize: 20, color: color),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

void playGiftSe(WidgetRef ref, GiftTaste t) =>
    playSe(ref, t == GiftTaste.love ? SoundEffect.love : SoundEffect.pet);

/// ことば・好み・増えたなかよし度
String giftLine(PetGrowth pet, IslandMaterial m, GiftTaste t) =>
    '「${GiftTastes.line(pet.speciesId, t, m.name)}」';

String giftResultText(IslandMaterial m, IslandUseResult r) =>
    '${r.taste!.mark} ${m.name}は「${r.taste!.label}」'
    '${r.firstTime ? 'みたい（好みが わかったよ！）' : ''}\n'
    'なかよし +${r.gained}';

/// もちものからおくったとき：反応を見せる
Future<void> showGiftReaction(
  BuildContext context, {
  required PetGrowth pet,
  required IslandMaterial material,
  required IslandUseResult result,
}) => showDialog<void>(
  context: context,
  builder: (c) => AlertDialog(
    key: const Key('gift-reaction'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GiftReaction(pet: pet, taste: result.taste!),
        const SizedBox(height: 8),
        Text(
          '${pet.name}${giftLine(pet, material, result.taste!)}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w700, height: 1.5),
        ),
        const SizedBox(height: 10),
        Text(
          giftResultText(material, result),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: Colors.grey.shade700,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(c).pop(),
        child: const Text('とじる'),
      ),
    ],
  ),
);
