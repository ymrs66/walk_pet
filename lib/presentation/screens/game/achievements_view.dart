import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/achievements/achievements.dart';
import '../../../domain/collection/collection.dart';
import '../../../domain/items/special_items.dart';
import '../../providers/growth_providers.dart';
import 'badge_collection_screen.dart';

/// ちいさな目標・達成記録（Phase 4f）。「きろく」画面の中に出す（タブは増やさない）
class AchievementsSection extends ConsumerWidget {
  const AchievementsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final done = {for (final r in ref.watch(achievementsProvider)) r.id: r};
    final facts = ref.watch(achievementFactsProvider);
    final all = ref.watch(shownAchievementsProvider);
    // まだのものを先に（次の目標が見えるように）、達成したものはあとに
    final order = [
      for (final a in all)
        if (!done.containsKey(a.id)) a,
      for (final a in all)
        if (done.containsKey(a.id)) a,
    ];
    return Column(
      key: const Key('achievements'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('ちいさな目標', style: TextStyle(fontWeight: FontWeight.w700)),
            const Spacer(),
            Text(
              '${done.length} / ${all.length}',
              key: const Key('achievements-count'),
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          '期限はありません。ごほうびのどうぐは 1 回だけもらえます',
          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
        ),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          key: const Key('open-badges'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const BadgeCollectionScreen()),
          ),
          icon: const Text('🏅'),
          label: const Text('バッジ・称号を見る'),
        ),
        const SizedBox(height: 4),
        for (final a in order)
          _AchievementTile(def: a, record: done[a.id], facts: facts),
      ],
    );
  }
}

class _AchievementTile extends StatelessWidget {
  const _AchievementTile({
    required this.def,
    required this.record,
    required this.facts,
  });
  final AchievementDef def;
  final AchievementRecord? record;
  final AchievementFacts facts;

  @override
  Widget build(BuildContext context) {
    final achieved = record != null;
    final reward = def.reward == null ? null : SpecialItems.byId(def.reward!);
    final prog = def.progress?.call(facts);
    final date = record?.achievedAt;
    return Card(
      key: Key('achievement-${def.id}'),
      elevation: 0,
      color: achieved ? const Color(0xFFFFF6D8) : Colors.grey.shade100,
      margin: const EdgeInsets.symmetric(vertical: 3),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Opacity(
              opacity: achieved ? 1 : 0.45,
              child: Text(
                def.shownEmoji(achieved: achieved),
                style: const TextStyle(fontSize: 24),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    def.shownTitle(achieved: achieved),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: achieved ? null : Colors.grey.shade700,
                    ),
                  ),
                  Text(
                    def.shownDescription(achieved: achieved),
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                  ),
                  if (!achieved && prog != null) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: LinearProgressIndicator(
                            value: prog.$2 == 0 ? 0 : prog.$1 / prog.$2,
                            minHeight: 5,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${prog.$1}/${prog.$2}',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ],
                    ),
                  ],
                  if (achieved && date != null && date.length >= 10)
                    Text(
                      '${date.substring(0, 10).replaceAll('-', '/')} 達成',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade600,
                      ),
                    ),
                ],
              ),
            ),
            if (reward != null)
              Tooltip(
                message: reward.name,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: achieved ? Colors.white : Colors.white70,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    achieved ? '${reward.emoji} もらった' : '${reward.emoji} ごほうび',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ),
            if (achieved)
              const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Icon(Icons.check_circle, color: Color(0xFFE0A800)),
              ),
          ],
        ),
      ),
    );
  }
}

/// 新しく達成したときのお知らせの文（ホームで 1 回出す）。
/// 前からのユーザーがまとめて認定されたときは、数をまとめて伝える
///
/// [collection]：手に入れた思い出の品。同じ目標で届いたきねんひんがあれば、一緒に知らせる
/// （前からの達成分は、まとめの 1 枚で知らせるので書かない。Ver.2.1）
String achievementNotice(
  List<AchievementRecord> fresh, {
  List<CollectRecord> collection = const [],
}) {
  if (fresh.isEmpty) return '';
  final ids = {for (final r in fresh) r.id};
  final keepsakes = [
    for (final r in collection)
      if (r.source == CollectRecord.achieved &&
          ids.contains(r.item.achievement))
        r.item,
  ];
  final text = _achievementText(fresh);
  return switch (keepsakes.length) {
    0 => text,
    1 => '$text\n🎁 きねんひん「${keepsakes.single.name}」が 図鑑に とどいたよ',
    _ => '$text\n🎁 きねんひんが ${keepsakes.length}こ 図鑑に とどいたよ',
  };
}

String _achievementText(List<AchievementRecord> fresh) {
  String rewardOf(AchievementRecord r) {
    final i = r.reward == null ? null : SpecialItems.byId(r.reward!);
    return i == null ? '' : '（${i.emoji} ${i.name}をもらった）';
  }

  if (fresh.length == 1) {
    final d = Achievements.byId(fresh.first.id);
    return '🏅 ちいさな目標「${d?.title ?? fresh.first.id}」を達成！'
        '${rewardOf(fresh.first)}';
  }
  final items = fresh.where((r) => r.reward != null).length;
  return '🏅 ちいさな目標を ${fresh.length} こ達成！'
      '${items > 0 ? 'どうぐを $items こもらったよ。' : ''}きろく で見てね';
}

/// ホームから開く「ちいさな目標」（Phase 4g の追加調整。中身は きろく と同じ）
class AchievementsScreen extends StatelessWidget {
  const AchievementsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('ちいさな目標')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: const [AchievementsSection()],
    ),
  );
}
