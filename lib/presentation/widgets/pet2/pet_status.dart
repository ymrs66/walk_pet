import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/clock.dart';
import '../../../data/models/food.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/satiety.dart';
import '../../providers/growth_providers.dart';
import '../../screens/game/profile_screen.dart';

/// 個体のステータス（プロフィール）を開く。ホーム・なかま・島の住人で共用
Future<void> openPetStatus(BuildContext context, WidgetRef ref, PetGrowth pet) {
  refreshPetStatus(ref);
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ProfileScreen(speciesId: pet.speciesId, petId: pet.id),
    ),
  );
}

Color satietyColor(int v) => v <= Satiety.hungryAt
    ? const Color(0xFFE57373)
    : v < Satiety.residentFloor
    ? const Color(0xFFFFB74D)
    : const Color(0xFF81C784);

/// ホームの名前の下：機嫌・満腹度・ステータスのボタンを 1 行で。
/// 文字が大きい・画面が狭いときは、折り返さずに縮める（ペットの場所を減らさない）
class HomePetStatusRow extends ConsumerWidget {
  const HomePetStatusRow({super.key, required this.pet, this.compact = false});
  final PetGrowth pet;

  /// 狭い画面：機嫌は絵文字だけ、ゲージは短く
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(petStatusProvider(pet.id));
    final egg = pet.stage == GrowthStage.egg;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            compact
                ? status.mood.emoji
                : '${status.mood.emoji} ${status.mood.label}',
            key: const Key('home-mood'),
            semanticsLabel: status.mood.label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          if (!egg) ...[
            SizedBox(width: compact ? 4 : 10),
            Semantics(
              label: '満腹度 ${status.satiety}',
              excludeSemantics: true,
              child: Row(
                key: const Key('home-satiety'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('🍙', style: TextStyle(fontSize: 12)),
                  const SizedBox(width: 4),
                  SizedBox(
                    width: compact ? 32 : 56,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: status.satiety / Satiety.max,
                        minHeight: 7,
                        color: satietyColor(status.satiety),
                        backgroundColor: Colors.black12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(width: 4),
          TextButton(
            key: const Key('home-status'),
            style: TextButton.styleFrom(
              padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10),
              minimumSize: const Size(48, 32),
              visualDensity: VisualDensity.compact,
            ),
            onPressed: () => openPetStatus(context, ref, pet),
            child: const Text('ステータス', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

/// 「😊 ごきげん　満腹度 80」（なかま・島の住人）
class PetStatusText extends ConsumerWidget {
  const PetStatusText({super.key, required this.pet});
  final PetGrowth pet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(petStatusProvider(pet.id));
    return Text(
      '${s.mood.emoji} ${s.mood.label}'
      '${pet.stage == GrowthStage.egg || pet.isFree ? '' : '　満腹度 ${s.satiety}'}',
      key: Key('status-text-${pet.id}'),
      style: const TextStyle(fontSize: 12),
    );
  }
}

/// ゲージ 1 本（ステータス画面）
class StatusGauge extends StatelessWidget {
  const StatusGauge({
    super.key,
    required this.label,
    required this.value,
    required this.text,
    required this.color,
    this.textKey,
  });
  final String label;
  final double value;
  final String text;
  final Color color;
  final Key? textKey;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(text, key: textKey, style: const TextStyle(fontSize: 13)),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: value.clamp(0.0, 1.0),
            minHeight: 10,
            color: color,
            backgroundColor: Colors.black12,
          ),
        ),
      ],
    ),
  );
}

/// おなかいっぱいのときに、ごはんをあげてよいか聞く。あげてよければ true。
/// 変身の木の実は、おなかのためではないので聞かない。たまごは おなかがすかないので聞かない
Future<bool> confirmFeedWhenFull(
  BuildContext context,
  PetGrowth pet,
  Food food,
) async {
  final now = Satiety.now(pet, AppClock.now());
  if (food.kind != FoodKind.normal ||
      pet.satiety == null ||
      pet.stage == GrowthStage.egg ||
      !Satiety.isFull(now)) {
    return true;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      title: const Text('おなか いっぱいみたい'),
      content: Text(
        '${pet.name}の満腹度は $now です。\n'
        '${food.name}を1つ使います。なかよし度は いつもどおり上がるけれど、'
        '満腹度は ${Satiety.max}までです。',
      ),
      actions: [
        TextButton(
          key: const Key('full-cancel'),
          onPressed: () => Navigator.of(c).pop(false),
          child: const Text('あとにする'),
        ),
        FilledButton(
          key: const Key('full-feed'),
          onPressed: () => Navigator.of(c).pop(true),
          child: const Text('それでもあげる'),
        ),
      ],
    ),
  );
  return ok ?? false;
}
