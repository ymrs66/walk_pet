import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/items/special_items.dart';
import '../../../core/config/build_flags.dart';
import '../../../domain/help/help_topics.dart';
import '../../../domain/pets/growth.dart';
import '../../providers/ad_providers.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/pet2/joy_pet.dart';
import '../help/help_widgets.dart';
import 'special_ad_reward_card.dart';

/// もちもの → どうぐ（Phase 4d）。特殊アイテムと、使用中の効果。
/// 画像ができるまでは絵文字で見せる。
class SpecialItemsView extends ConsumerWidget {
  const SpecialItemsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(specialItemsProvider);
    final boosts = ref.watch(boostsProvider).where((b) => !b.ended).toList();
    final freeIds = {
      for (final p in ref.watch(petsProvider))
        if (p.isFree) p.id,
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        FirstHint(topic: HelpTopics.items),
        // どうぐの相手（Ver.2.1）：ホームで見ている子ではなく、おさんぽ相棒
        if (ref.watch(growthSupportedProvider))
          Padding(
            key: const Key('items-partner-note'),
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Text(
              '👣 どうぐは、おさんぽ相棒の ${ref.watch(growthProvider).name}に使います'
              '（島に効く どうぐは、島ぜんたい）',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade800),
            ),
          ),
        if (boosts.isNotEmpty) ...[
          const _Heading('つかっているどうぐ'),
          for (final b in boosts) ActiveBoostTile(boost: b),
          const SizedBox(height: 8),
        ],
        const _Heading('もっているどうぐ'),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 8),
            child: Text(
              'まだどうぐはありません。\n探索や成長のお祝いで、ときどき手に入るようになります。',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade700, height: 1.6),
            ),
          ),
        for (final item in SpecialItems.all)
          if ((items[item.id] ?? 0) > 0)
            _ItemTile(
              item: item,
              count: items[item.id]!,
              // 島で自由に暮らす子の効果は止まっているので、別の子に使える（Phase 4n）
              active: boosts.any(
                (b) => b.effect == item.effect && !freeIds.contains(b.petId),
              ),
            ),
        // 動画でもらう（Phase 4k：いまは開発用データ＋テスト広告だけ）
        // BuildFlags.devTools は、本番ビルドからこの部品ごと取り除くため
        if (BuildFlags.devTools && ref.watch(specialAdRewardsEnabledProvider))
          const SpecialAdRewardCard(),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
    ),
  );
}

class _ItemTile extends ConsumerWidget {
  const _ItemTile({
    required this.item,
    required this.count,
    required this.active,
  });
  final SpecialItem item;
  final int count;

  /// 同じ種類の効果が使用中（終わるまで使えない）
  final bool active;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
    elevation: 0,
    color: Colors.white,
    margin: const EdgeInsets.only(bottom: 6),
    child: ListTile(
      key: Key('special-${item.id}'),
      leading: Text(item.emoji, style: const TextStyle(fontSize: 30)),
      title: Text('${item.name}  ×$count'),
      subtitle: Text(
        active ? '${item.description}\n（使用中。終わったらまた使えます）' : item.description,
        style: const TextStyle(fontSize: 12),
      ),
      isThreeLine: active,
      trailing: FilledButton.tonal(
        key: Key('use-${item.id}'),
        onPressed: active ? null : () => useSpecialItemFlow(context, ref, item),
        child: const Text('使う'),
      ),
    ),
  );
}

/// 使用中の効果（残りの歩数・回数）
class ActiveBoostTile extends ConsumerWidget {
  const ActiveBoostTile({super.key, required this.boost});
  final ActiveBoost boost;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = boost.item;
    final pets = ref.watch(petsProvider);
    final today = ref.watch(stepProvider).valueOrNull?.date;
    final progress = boost.total == 0 ? 0.0 : boost.used / boost.total;
    final note = boostNote(boost, pets, today);
    return Card(
      elevation: 0,
      color: const Color(0xFFFFF6DD),
      margin: const EdgeInsets.only(bottom: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Row(
          children: [
            Text(item?.emoji ?? '✨', style: const TextStyle(fontSize: 28)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${item?.name ?? boost.itemId}  ${boostRemainingText(boost)}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: progress.clamp(0, 1),
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  if (note != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      note,
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「のこり 1,200歩」「のこり 2回」
String boostRemainingText(ActiveBoost b) =>
    b.effect.bySteps ? 'のこり ${_comma(b.remaining)}歩' : 'のこり ${b.remaining}回';

/// 補足（だれに使ったか・いつから効くか）
String? boostNote(ActiveBoost b, List<PetGrowth> pets, String? today) {
  final notes = <String>[];
  if (today != null && b.startDate.compareTo(today) > 0) {
    notes.add('あしたの歩数から効きます');
  }
  if (b.effect == SpecialEffect.energyBoost) {
    final pet = pets.where((p) => p.id == b.petId).firstOrNull;
    if (pet != null) {
      notes.add(
        pet.isPartner
            ? '${pet.name}の育成エネルギーが ${_times(b.rate)}ばい'
            : pet.isFree
            ? '${pet.name}に使用中（島で暮らすあいだは お休み。お迎えして おさんぽ相棒になると、また進みます）'
            : '${pet.name}に使用中（また いっしょに おさんぽすると、進みます）',
      );
    }
  }
  return notes.isEmpty ? null : notes.join('　');
}

String _times(int percent) => percent % 100 == 0
    ? '${percent ~/ 100}'
    : (percent / 100).toStringAsFixed(1);

String _comma(int n) =>
    n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// 使う：確認 → 使う → 演出
Future<void> useSpecialItemFlow(
  BuildContext context,
  WidgetRef ref,
  SpecialItem item,
) async {
  final partner = ref.read(petsProvider).where((p) => p.isPartner).firstOrNull;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true, // 大きい文字でも、最後まで読める
      title: Text('${item.emoji} ${item.name}を使う？'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item.description),
          const SizedBox(height: 10),
          Text(switch (item.effect) {
            SpecialEffect.energyBoost =>
              'おさんぽ相棒の ${partner?.name ?? ''}に使います。もう とどいている歩数には効きません。'
                  '同じどうぐは、効果が終わるまで重ねて使えません。',
            SpecialEffect.islandBoost ||
            SpecialEffect.rareBoost ||
            SpecialEffect.extraMaterial =>
              '島ぜんたいに効きます。もう とどいている歩数・もう見つけた物には効きません。'
                  '同じどうぐは、効果が終わるまで重ねて使えません。',
            SpecialEffect.affinity => 'おさんぽ相棒の ${partner?.name ?? ''}といっしょに食べます。',
            SpecialEffect.dreamExtend =>
              'おさんぽ相棒の ${partner?.name ?? ''}の いまのゆめのすがたが、1日長くつづきます。',
          }, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
          const SizedBox(height: 6),
          Text(
            '実際の歩数・ヘルスケアの記録は変わりません。',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('special-cancel'),
          onPressed: () => Navigator.pop(c, false),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('special-use'),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('使う'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final r = await ref.read(gameActionsProvider).useSpecialItem(item.id);
  if (!context.mounted) return;
  final message = switch (r.status) {
    ItemUseStatus.none => 'どうぐがありません',
    ItemUseStatus.alreadyActive => '同じどうぐを使っているところです（終わったらまた使えます）',
    ItemUseStatus.notApplicable => switch (item.effect) {
      SpecialEffect.dreamExtend => 'いまは ゆめのすがた ではないので使えません',
      _ => 'いまは使えません',
    },
    ItemUseStatus.used => null,
  };
  if (message != null) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
    return;
  }
  final effectText = switch (item.effect) {
    SpecialEffect.energyBoost =>
      'これから とどく ${_comma(item.amount)}歩ぶん、育成エネルギーが ${_times(item.rate)}ばい！',
    SpecialEffect.islandBoost =>
      'これから とどく ${_comma(item.amount)}歩ぶん、島の探索がはかどるよ',
    SpecialEffect.rareBoost => 'これからの探索 ${item.amount}回、めずらしい物が見つかりやすい',
    SpecialEffect.extraMaterial => 'つぎの探索で、素材を ${item.rate}つ多く持ち帰るよ',
    SpecialEffect.affinity => 'なかよし度 +${r.gained}',
    SpecialEffect.dreamExtend => 'ゆめのすがたが ${r.gained}日のびたよ',
  };
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true, // 大きい文字でも、最後まで読める
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const JoyPet(size: 84),
          const SizedBox(height: 8),
          Text(
            '${item.emoji} ${item.name}を使ったよ！',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(effectText, textAlign: TextAlign.center),
          if (r.startsTomorrow) ...[
            const SizedBox(height: 8),
            Text(
              'いまは歩数を確認できなかったので、あしたの歩数から効きます',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
            ),
          ],
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('やったー！'),
        ),
      ],
    ),
  );
  cheerPet(ref.read(petJoyProvider.notifier), '${item.name}、うれしいな！');
}
