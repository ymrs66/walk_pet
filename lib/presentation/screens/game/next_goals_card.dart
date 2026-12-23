import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/clock.dart';
import '../../../domain/home/next_goals.dart';
import '../../providers/growth_providers.dart';
import '../../providers/tab_request.dart';
import '../../widgets/pet2/pet_status.dart';
import '../island/island_events_screen.dart';
import '../../widgets/big_text.dart';
import 'achievements_view.dart';

/// ホームに出す「つぎの お楽しみ」（件数は画面の広さで決まる。2 件まで）
final nextGoalsProvider = Provider.autoDispose.family<List<NextGoal>, int>((
  ref,
  limit,
) {
  if (!ref.watch(growthSupportedProvider)) return const [];
  return NextGoals.pick(
    pet: ref.watch(growthProvider),
    island: ref.watch(islandProvider),
    finds: ref.watch(islandFindsProvider),
    specialItems: ref.watch(specialItemsProvider),
    boosts: ref.watch(boostsProvider),
    achievements: ref.watch(shownAchievementsProvider),
    achieved: {for (final r in ref.watch(achievementsProvider)) r.id},
    facts: ref.watch(achievementFactsProvider),
    day: _day(AppClock.now()),
    limit: limit,
    multi: ref.watch(switchablePetsProvider.select((l) => l.length >= 2)),
  );
});

/// 端末の日付の通し番号（日替わりの案内に使う）
int _day(DateTime d) =>
    DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

/// つぎの お楽しみ（Phase 6-3e）。押すと、くわしい画面へ
class NextGoalsCard extends ConsumerWidget {
  const NextGoalsCard({super.key, required this.limit});

  /// 出す件数（狭い画面・ほかの案内があるときは 1 件）
  final int limit;

  void _open(BuildContext context, WidgetRef ref, NextGoalLink link) {
    switch (link) {
      case NextGoalLink.island:
        openShellTab(ref, ShellTab.island);
      case NextGoalLink.items:
        openInventoryTab(ref, InventoryTab.tools);
      case NextGoalLink.status:
        openPetStatus(context, ref, ref.read(growthProvider));
      case NextGoalLink.events:
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const IslandEventsScreen()),
        );
      case NextGoalLink.achievements:
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const AchievementsScreen()),
        );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goals = ref.watch(nextGoalsProvider(limit));
    if (goals.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('next-goals'),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Material(
        color: Colors.white.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (final g in goals)
              Semantics(
                button: true,
                hint: 'つぎの お楽しみ',
                child: InkWell(
                  key: Key('next-goal-${g.id}'),
                  onTap: () => _open(context, ref, g.link),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: _GoalText('${g.emoji}  ${g.text}')),
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: Colors.grey.shade600,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 案内の 1 行。少し長いだけなら 1 行のまま少し縮める（ペットの場所を減らさない）。
/// 縮めると読みにくくなるほど長いとき（相棒の名前が入ったときなど）は 2 行に折り返す（Ver.2.1）
class _GoalText extends StatelessWidget {
  const _GoalText(this.text);
  final String text;

  /// これより小さく縮めるなら、折り返す
  static const _minScale = 0.8;

  static const _style = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w600,
    color: Color(0xFF33402F),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: _style),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      if (width * _minScale <= box.maxWidth) {
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(text, maxLines: 1, style: _style),
        );
      }
      return Text(
        text,
        maxLines: linesFor(context, 2),
        overflow: TextOverflow.ellipsis,
        style: _style,
      );
    },
  );
}
