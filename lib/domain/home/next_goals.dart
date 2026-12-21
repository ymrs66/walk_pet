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
/// - 2 件のとき：**今できること**（受け取れるおみやげ、なければ使えるどうぐ）＋ **次に目指すこと** 1 件。
///   今できることがなければ、次に目指すことを 2 件
/// - 1 件のとき（狭い画面）：おみやげ → 次に目指すこと。どうぐは、取っておく人の目標を隠すので出さない
/// - 次に目指すこと：1 日おきに「いちばん近いもの」と「ほかのものを順番に」。同じ日は変わらない。
///   達成間近のまま止まった目標があっても、成長・エリアが何日も隠れないように
/// - 育成エネルギー・探索ポイントは、どうぐの効果で歩数より多くたまるので、**「歩」とは書かない**
/// - まだ見ぬエリア・秘密の目標の名前は出さない。毎日の歩数や連続記録で急かすものは出さない
/// - どうぐ・成長・なかよし度は、おさんぽ相棒（[pet]）のこと。ホームで別の子を見ていても
///   取りちがえないように、相棒に効くどうぐには名前を出す。2 匹以上（[multi]）なら
///   「おさんぽ相棒の」を添え、成長・なかよし度にも名前を付ける（Ver.2.1）
class NextGoals {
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
    int day = 0,
    int limit = max,
    bool multi = false,
  }) {
    final waiting = finds.where((f) => f.claimable).length;
    final aims = _aims(
      [
        ?_growth(pet, multi: multi),
        ?_area(island),
        ?_bond(pet, multi: multi),
        ?_achievement(achievements, achieved, facts),
      ],
      day,
      growthSoon: pet.nearGrowth && !pet.evolutionPending,
    );
    final tool = _usable(specialItems, boosts, pet);
    final item = tool == null
        ? null
        : NextGoal(
            id: 'item',
            emoji: tool.emoji,
            text: !_forPartner(tool.effect)
                ? '${tool.name}を 使えるよ'
                : multi
                ? 'おさんぽ相棒の ${pet.name}に ${tool.name}を 使えるよ'
                : '${pet.name}に ${tool.name}を 使えるよ',
            link: NextGoalLink.items,
          );
    final itemFirst = waiting == 0 && limit > 1;
    return [
      if (waiting > 0)
        NextGoal(
          id: 'souvenir',
          emoji: '🎁',
          text: '島のおみやげが $waiting件 とどいているよ',
          link: NextGoalLink.events,
        ),
      if (itemFirst) ?item,
      ...aims,
      if (!itemFirst) ?item,
    ].take(limit).toList();
  }

  /// 次に目指すことの並び（[all] は決まった順）。偶数の日はいちばん近いもの、
  /// 奇数の日は残りを順番に先頭へ。2 番目からは近い順
  static List<NextGoal> _aims(
    List<NextGoal> all,
    int day, {
    bool growthSoon = false,
  }) {
    if (all.length < 2) return all;
    // もうすぐ成長する日は、いつも先頭に
    if (growthSoon) return [all.first, ..._aims(all.sublist(1), day)];
    final sorted = [...all]..sort((a, b) => b.progress!.compareTo(a.progress!));
    if (day.isEven) return sorted;
    final rest = [...all]..remove(sorted.first);
    final lead = rest[(day ~/ 2) % rest.length];
    return [lead, ...sorted.where((g) => g != lead)];
  }

  /// おさんぽ相棒に効くどうぐ（シューズ・なかよしの実・ゆめの鈴）。
  /// コンパス・クローバー・バッグは島の探索に効くので、名前は付けない
  static bool _forPartner(SpecialEffect e) =>
      e == SpecialEffect.energyBoost ||
      e == SpecialEffect.affinity ||
      e == SpecialEffect.dreamExtend;

  /// 2 匹以上のとき、相棒の名前を前に付ける
  static String _who(PetGrowth p, bool multi) => multi ? '${p.name}の ' : '';

  static NextGoal? _growth(PetGrowth p, {bool multi = false}) {
    if (p.branchPending || p.evolutionPending) return null; // 進化の案内が別に出る
    final from = p.previousThreshold;
    final to = p.nextThreshold;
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
      text: p.nearGrowth
          ? '${multi ? '${p.name}は ' : ''}もうすぐ ${p.stage == GrowthStage.egg ? 'うまれるよ' : '成長するよ'}！ あと ${_n(left)}'
          : '${_who(p, multi)}$whatまで 育成エネルギー あと ${_n(left)}',
      link: NextGoalLink.status,
      progress: p.stageProgress,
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

  static NextGoal? _bond(PetGrowth p, {bool multi = false}) {
    if (p.stage == GrowthStage.egg) return null;
    final left = BondLevel.maxAffinity - p.affinity;
    if (left <= 0) return null;
    return NextGoal(
      id: 'bond',
      emoji: '💗',
      text: '${_who(p, multi)}「${BondLevel.partner.label}」まで なかよし度 あと $left',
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
