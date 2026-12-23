import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/achievements/achievements.dart';
import '../../../domain/items/special_items.dart';
import '../../providers/growth_providers.dart';
import '../../providers/honor_provider.dart';
import '../../widgets/big_text.dart';

/// バッジ・称号のコレクション（Phase 4j）。
///
/// - バッジ：達成記録 1 つにつき 1 つ（達成記録をそのまま見せる。別の保存データは持たない）
/// - 称号：一部の達成でもらえる呼び名。選ぶとホームの名前の上に出る。見た目だけで効果はない
/// - まだのバッジは影だけ。島のエリアなど秘密のものは「？？？」のまま（ネタバレしない）
class BadgeCollectionScreen extends ConsumerWidget {
  const BadgeCollectionScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final done = {for (final r in ref.watch(achievementsProvider)) r.id: r};
    final shown = ref.watch(shownAchievementsProvider);
    final honors = [
      for (final a in shown)
        if (a.honor != null) a,
    ];
    final selected = ref.watch(honorProvider);
    final got = honors.where((a) => done.containsKey(a.id)).length;
    final badges = shown.where((a) => done.containsKey(a.id)).length;
    return Scaffold(
      appBar: AppBar(title: const Text('バッジ・称号')),
      body: ListView(
        key: const Key('badge-collection'),
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '称号  $got / ${honors.length}',
            key: const Key('honor-count'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text(
            'えらぶと、ホームの名前の上に出ます（見た目だけ）',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                key: const Key('honor-none'),
                label: const Text('なし'),
                selected: selected == null,
                onSelected: (_) =>
                    ref.read(honorIdProvider.notifier).select(null),
              ),
              for (final a in honors)
                if (done.containsKey(a.id))
                  ChoiceChip(
                    key: Key('honor-${a.id}'),
                    label: Text(a.honor!),
                    selected: selected?.id == a.id,
                    onSelected: (_) =>
                        ref.read(honorIdProvider.notifier).select(a.id),
                  ),
              if (got < honors.length)
                Chip(
                  label: Text('？？？ あと ${honors.length - got}'),
                  backgroundColor: Colors.grey.shade100,
                ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            'バッジ  $badges / ${shown.length}',
            key: const Key('badge-count'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 12,
            children: [
              for (final a in shown) _Badge(def: a, record: done[a.id]),
            ],
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.def, required this.record});
  final AchievementDef def;
  final AchievementRecord? record;

  @override
  Widget build(BuildContext context) {
    final achieved = record != null;
    final title = def.shownTitle(achieved: achieved);
    return Semantics(
      button: true,
      label: '$title${achieved ? '（達成）' : '（まだ）'}',
      excludeSemantics: true,
      child: InkWell(
        key: Key('badge-${def.id}'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => _show(context),
        child: SizedBox(
          width: 92,
          child: Column(
            children: [
              Container(
                width: 60,
                height: 60,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: achieved
                      ? const Color(0xFFFFF1C9)
                      : Colors.grey.shade200,
                  border: Border.all(
                    width: 3,
                    color: achieved
                        ? const Color(0xFFE0A800)
                        : Colors.grey.shade300,
                  ),
                ),
                child: Opacity(
                  opacity: achieved ? 1 : 0.3,
                  child: Text(
                    def.shownEmoji(achieved: achieved),
                    // 円の中の絵文字は、文字の大きさの設定で はみ出さないように固定
                    textScaler: TextScaler.noScaling,
                    style: const TextStyle(fontSize: 26),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: linesFor(context, 2),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: achieved ? null : Colors.grey.shade600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _show(BuildContext context) {
    final achieved = record != null;
    final reward = def.reward == null ? null : SpecialItems.byId(def.reward!);
    final date = record?.achievedAt;
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true, // 大きい文字でも、最後まで読める
        title: Text(
          '${def.shownEmoji(achieved: achieved)} '
          '${def.shownTitle(achieved: achieved)}',
        ),
        content: Text(
          [
            def.shownDescription(achieved: achieved),
            if (achieved && date != null && date.length >= 10)
              '${date.substring(0, 10).replaceAll('-', '/')} 達成',
            if (reward != null) 'ごほうび：${reward.emoji} ${reward.name}',
            if (def.honor != null) '称号：${achieved ? def.honor : '？？？'}',
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(c).pop(),
            child: const Text('とじる'),
          ),
        ],
      ),
    );
  }
}
