import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/clock.dart';
import '../../../data/models/food.dart';
import '../../../data/models/pet.dart';
import '../../../domain/pets/appetite.dart';
import '../../../domain/pets/food_taste.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/personality.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/satiety.dart';
import '../../../domain/pets/sleep.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/food_helpers.dart';
import '../../widgets/pet2/pet_status.dart';

/// ごはんをあげた結果（画面に見せる分）
@immutable
class FeedView {
  const FeedView({
    required this.status,
    required this.line,
    this.taste = FoodTaste.normal,
    this.expression = PetExpression.normal,
    this.affinity = 0,
    this.satiety = 0,
    this.growth = 0,
  });

  final FeedStatus status;

  /// ペットのひとこと（好み ＋ 満腹度 ＋ 寝起き）
  final String line;
  final FoodTaste taste;

  /// 断ったときの表情
  final PetExpression expression;

  /// 増えたなかよし度・満腹度（変身の木の実は 0）
  final int affinity;
  final int satiety;

  /// ごはんで入った育成エネルギー（Ver.2.1。0 なら出さない）
  final int growth;

  /// 「なかよし度 +4（だいすき）　満腹度 +15　そだち +120」
  String get gains => [
    if (affinity > 0)
      'なかよし度 +$affinity${taste == FoodTaste.normal ? '' : '（${taste.label}）'}',
    if (satiety > 0) '満腹度 +$satiety',
    if (growth > 0) 'そだち +$growth',
  ].join('　');
}

/// ごはんの途中か（連打・2 つの画面からの同時の操作で、2 つ減らさない）
final _feedingProvider = StateProvider<bool>((ref) => false);

/// ごはんをあげている途中か（Ver.2.1：途中はホームの子を切り替えない）
bool feedingNow(WidgetRef ref) => ref.read(_feedingProvider);

/// ごはんをあげる（Phase 4o）。**ホームともちものは、どちらもここを通る**
/// （確認・断るかどうか・反応のことばを 1 か所で決める）。やめた・処理中なら null。
///
/// [petId]（Ver.2.1）：あげる子。押した瞬間に決めた ID を渡し、確認・保存・結果まで同じ子を使う
/// （途中で見ている子が替わっても、読みなおさない）。null ならパートナー。
/// その子がいなければ、何も減らさずに [FeedStatus.unavailable] を返す
Future<FeedView?> giveFood(
  BuildContext context,
  WidgetRef ref,
  Food food, {
  String? petId,
}) async {
  final busy = ref.read(_feedingProvider.notifier);
  if (busy.state) return null;
  busy.state = true;
  try {
    final id = petId ?? ref.read(growthProvider).id;
    PetGrowth? find() => petById(ref.read(petsProvider), id);
    final pet = find();
    if (pet == null) {
      return const FeedView(status: FeedStatus.unavailable, line: '');
    }
    final normal = food.kind == FoodKind.normal;
    // 断るときは食材が減らないので、確認を出さずに、そのまま反応を見せる
    final refuses = normal && Appetite.refuses(pet, AppClock.now());
    if (!refuses && !await confirmFeedWhenFull(context, pet, food)) return null;
    final rest = ref.read(petStatusProvider(pet.id)).rest;
    final before = Satiety.now(pet, AppClock.now());
    if (!context.mounted) return null;
    final r = await ref.read(gameActionsProvider).offerFood(food.id, petId: id);
    if (r.refused) {
      final p =
          ref.read(devPersonalityActiveProvider) ??
          Personalities.of(pet.speciesId);
      return FeedView(
        status: r.status,
        line: r.line,
        expression: Appetite.expressionOf(p, r.step),
      );
    }
    if (!r.ok) return FeedView(status: r.status, line: '');
    final after = Satiety.now(find() ?? pet, AppClock.now());
    final taste = normal
        ? FoodTastes.of(pet.speciesId, food.id)
        : FoodTaste.normal;
    final counts =
        normal && pet.satiety != null && pet.stage != GrowthStage.egg;
    return FeedView(
      status: r.status,
      taste: taste,
      line: [
        if (rest == PetRest.sleeping) 'むにゃ……ごはん！？',
        FoodTastes.reaction(taste, food.name) ??
            getTransformFeedingReaction(
              PetForm.values.asNameMap()[pet.form] ?? PetForm.normal,
              food.id,
            ),
        if (counts) ?Appetite.note(before: before, after: after),
      ].join('\n'),
      affinity: normal ? FoodTastes.affinityGain(food.expValue, taste) : 0,
      satiety: counts && after > before ? after - before : 0,
      growth: r.growth,
    );
  } finally {
    busy.state = false;
  }
}

/// いまごはんを食べられない理由（食べられるなら何も出さない）。ごはんを選ぶ画面・もちもの・ステータス
class AppetiteNotice extends ConsumerWidget {
  const AppetiteNotice({super.key, required this.pet});
  final PetGrowth pet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(petStatusTickProvider);
    final now = AppClock.now();
    final left = Appetite.left(pet, now);
    if (left == null && !Appetite.refuses(pet, now)) {
      return const SizedBox.shrink();
    }
    final text = left == null
        ? 'いまは おなかいっぱいみたい（断っても、食材は へりません）'
        : '${Appetite.guide}（あと ${(left.inSeconds / 60).ceil()}分くらい）';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Text(
        '😮‍💨 $text',
        key: const Key('appetite-notice'),
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 12, color: Color(0xFF8D5A2B)),
      ),
    );
  }
}
