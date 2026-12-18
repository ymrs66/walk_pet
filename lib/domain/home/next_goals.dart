import '../achievements/achievements.dart';
import '../island/island.dart';
import '../items/special_items.dart';
import '../pets/bond.dart';
import '../pets/growth.dart';

/// 押したときに開く画面
enum NextGoalLink { events, island, status, achievements, items }

/// ホームの「つぎの お楽しみ」1 件（Phase 6-3e）
class NextGoal {
  const NextGoal({
    required this.id,
    required this.emoji,
    required this.text,
    required this.link,
    this.progress,
  });
  final String id;
  final String emoji;
  final String text;
  final NextGoalLink link;

  /// 進み具合（0〜1。数で測れないものは null）
  final double? progress;
}

/// ホームに出す案内を選ぶ（純粋な関数）。
///
/// - 優先：受け取れるおみやげ → もうすぐ届くもの（[near] 以上。近い順）→ 使えるどうぐ → そのほか近い順
/// - 育成エネルギー・探索ポイントは、どうぐの効果で歩数より多くたまるので、**「歩」とは書かない**
/// - まだ見ぬエリア・秘密の目標の名前は出さない。毎日の歩数や連続記録で急かすものは出さない
class NextGoals {
  static const near = 0.8;
  static const max = 2;

  /// ちいさな目標は、これ以上進んだものだけ（「もうすぐ」でなければ出さない）
  static const achievementFrom = 0.6;

  static List<NextGoal> pick({
    required PetGrowth pet,
    required IslandState island,
    required List<IslandFindRecord> finds,
    Map<String, int> specialItems = const {},
    List<ActiveBoost> boosts = const [],
    List<AchievementDef> achievements = const [],
    Set<String> achieved = const {},
    AchievementFacts facts = const AchievementFacts(),
    int limit = max,
  }) {
    final waiting = finds.where((f) => f.claimable).length;
    final measured = <NextGoal>[
      ?_growth(pet),
      ?_area(island),
      ?_bond(pet),
      ?_achievement(achievements, achieved, facts),
    ]..sort((a, b) => b.progress!.compareTo(a.progress!));
    final item = _usable(specialItems, boosts, pet);
    return [
      if (waiting > 0)
        NextGoal(
          id: 'souvenir',
          emoji: '🎁',
          text: '島のおみやげが $waiting件 とどいているよ',
          link: NextGoalLink.events,
        ),
      ...measured.where((g) => g.progress! >= near),
      if (item != null)
        NextGoal(
          id: 'item',
          emoji: item.emoji,
          text: '${item.name}を 使えるよ',
          link: NextGoalLink.items,
        ),
      ...measured.where((g) => g.progress! < near),
    ].take(limit).toList();
  }

  static NextGoal? _growth(PetGrowth p) {
    if (p.branchPending || p.evolutionPending) return null; // 進化の案内が別に出る
    final from = p.previousThreshold();
    final to = p.nextThreshold();
    final left = to - p.energy;
    if (left <= 0 || to <= from) return null;
    final what = switch (p.stage) {
      GrowthStage.egg => 'うまれる',
      GrowthStage.light => '次の星',
      _ => '次の成長',
    };
    return NextGoal(
      id: 'growth',
      emoji: '🌱',
      text: '$whatまで 育成エネルギー あと ${_n(left)}',
      link: NextGoalLink.status,
      progress: ((p.energy - from) / (to - from)).clamp(0.0, 1.0),
    );
  }

  static NextGoal? _area(IslandState s) {
    final left = s.toNext;
    final next = s.next;
    if (left == null || next == null || left <= 0) return null;
    final from = IslandCatalog.areas
        .where((a) => a.points < next.points)
        .fold(0, (m, a) => a.points > m ? a.points : m);
    return NextGoal(
      id: 'area',
      emoji: '🗺️',
      text: '新しい場所まで 探索ポイント あと ${_n(left)}',
      link: NextGoalLink.island,
      progress: ((s.points - from) / (next.points - from)).clamp(0.0, 1.0),
    );
  }

  static NextGoal? _bond(PetGrowth p) {
    if (p.stage == GrowthStage.egg) return null;
    final left = BondLevel.maxAffinity - p.affinity;
    if (left <= 0) return null;
    return NextGoal(
      id: 'bond',
      emoji: '💗',
      text: '「${BondLevel.partner.label}」まで なかよし度 あと $left',
      link: NextGoalLink.status,
      progress: (p.affinity / BondLevel.maxAffinity).clamp(0.0, 1.0),
    );
  }

  /// もうすぐ達成の ちいさな目標（いちばん近い 1 つ）
  static NextGoal? _achievement(
    List<AchievementDef> all,
    Set<String> achieved,
    AchievementFacts facts,
  ) {
    NextGoal? best;
    for (final a in all) {
      // なかよし度は別に出す。連続記録は、毎日歩くことを急かさないために出さない
      if (achieved.contains(a.id) ||
          a.secret ||
          a.id.startsWith('affinity_') ||
          a.id.startsWith('streak_')) {
        continue;
      }
      final (now, goal) = a.progress?.call(facts) ?? (0, 0);
      if (goal <= 0 || now >= goal) continue;
      final p = now / goal;
      if (p < achievementFrom || p <= (best?.progress ?? 0)) continue;
      best = NextGoal(
        id: 'achievement',
        emoji: '🏆',
        text: '目標「${a.title}」まで あと ${_n(goal - now)}',
        link: NextGoalLink.achievements,
        progress: p,
      );
    }
    return best;
  }

  /// 持っていて、いま使えるどうぐ
  static SpecialItem? _usable(
    Map<String, int> items,
    List<ActiveBoost> boosts,
    PetGrowth pet,
  ) {
    final active = {
      for (final b in boosts)
        if (!b.ended && (b.petId == null || b.petId == pet.id)) b.effect,
    };
    for (final i in SpecialItems.all) {
      if ((items[i.id] ?? 0) <= 0 || active.contains(i.effect)) continue;
      if (i.effect == SpecialEffect.dreamExtend && pet.form == 'normal') {
        continue;
      }
      if (i.effect == SpecialEffect.affinity && pet.stage == GrowthStage.egg) {
        continue;
      }
      return i;
    }
    return null;
  }

  static String _n(int n) => n.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
}
