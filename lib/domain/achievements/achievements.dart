import 'package:flutter/foundation.dart';

import '../island/island.dart';
import '../pets/growth.dart';

/// ちいさな目標・達成記録（Phase 4f・暫定）。
///
/// - 期限なし。一度達成したら消えない（DB の `achievements`、主キーは ID）
/// - 特殊アイテムのごほうびも同じしくみ。**達成の行を初めて書けたときだけ**アイテムを足すので、
///   同じ達成で二重にもらうことはない（再起動・再同期・同じ処理の重なりでも）
/// - 判定は「いまのデータ」から（図鑑の記録・ペット・島・連続記録）。
///   そのため、前からのユーザーがすでに満たしている条件も、次の起動で 1 回だけ認定される
///
/// 名前・条件・ごほうびはこのファイルだけで変えられる。
@immutable
class AchievementDef {
  const AchievementDef({
    required this.id,
    required this.title,
    required this.description,
    required this.emoji,
    required this.met,
    this.reward,
    this.progress,
    this.secret = false,
  });

  final String id;
  final String title;
  final String description;
  final String emoji;

  /// 達成するまで中身を見せない（島のエリアの名前など、見つけるまでの楽しみ）。
  /// 未達成のあいだは [shownTitle]・[shownDescription]・[shownEmoji] を出す
  final bool secret;

  /// 画面に出すタイトル（未達成の秘密の目標は「？？？を 発見」）
  String shownTitle({required bool achieved}) =>
      secret && !achieved ? '？？？を 発見' : title;

  /// 画面に出す説明
  String shownDescription({required bool achieved}) =>
      secret && !achieved ? '島の まだ見ぬ場所を 見つける' : description;

  /// 画面に出すアイコン
  String shownEmoji({required bool achieved}) =>
      secret && !achieved ? '❔' : emoji;

  /// 特殊アイテムのごほうび（なければ null）
  final String? reward;

  /// 達成したか
  final bool Function(AchievementFacts f) met;

  /// 進み具合（表示用。数で測れるものだけ）：(いま, 目標)
  final (int, int) Function(AchievementFacts f)? progress;
}

/// 判定に使う、いまのデータ（純粋な値）
@immutable
class AchievementFacts {
  const AchievementFacts({
    this.discoveries = const {},
    this.pets = const [],
    this.unlockedAreas = const {},
    this.bestStreak = 0,
  });

  /// 図鑑の記録（DiscoveryKey・素材の discoveryKey）
  final Set<String> discoveries;
  final List<PetFact> pets;
  final Set<String> unlockedAreas;

  /// いちばん長かった連続記録（日）
  final int bestStreak;

  /// 図鑑に記録されたことのある段階（どの種族でも）
  bool reachedStage(GrowthStage s) =>
      pets.any((p) => p.stage.index >= s.index) ||
      discoveries.any((k) {
        final parts = k.split('/');
        if (parts.length != 3 || parts.first == 'form') return false;
        final st = GrowthStage.values.where((g) => g.name == parts[1]);
        return st.isNotEmpty && st.first.index >= s.index;
      });

  int get materialKinds =>
      discoveries.where((k) => k.startsWith('material:')).length;
  bool get dreamed => discoveries.any((k) => k.startsWith('form/'));
  int get speciesCount => {for (final p in pets) p.speciesId}.length;
  int get residents => pets.where((p) => !p.isPartner).length;
  int get bestAffinity =>
      pets.fold(0, (m, p) => p.affinity > m ? p.affinity : m);
}

@immutable
class PetFact {
  const PetFact({
    required this.speciesId,
    required this.stage,
    required this.affinity,
    required this.isPartner,
  });
  final String speciesId;
  final GrowthStage stage;
  final int affinity;
  final bool isPartner;
}

/// 達成の一覧（並びは表示の順）
class Achievements {
  static (int, int) _count(int now, int goal) =>
      (now > goal ? goal : now, goal);

  static final List<AchievementDef> all = [
    AchievementDef(
      id: 'hatch',
      title: 'はじめての ふ化',
      description: 'たまごを かえす',
      emoji: '🐣',
      reward: 'boost_shoes',
      met: (f) => f.reachedStage(GrowthStage.baby),
    ),
    AchievementDef(
      id: 'grow_child',
      title: 'すくすく',
      description: 'こどもまで そだてる',
      emoji: '🌱',
      reward: 'friendship_berry',
      met: (f) => f.reachedStage(GrowthStage.child),
    ),
    AchievementDef(
      id: 'grow_adult',
      title: 'おとなの なかま入り',
      description: 'おとなまで そだてる',
      emoji: '🌳',
      reward: 'magic_compass',
      met: (f) => f.reachedStage(GrowthStage.adult),
    ),
    AchievementDef(
      id: 'grow_light',
      title: 'ひかりの すがた',
      description: 'ひかりまで そだてる',
      emoji: '✨',
      met: (f) => f.reachedStage(GrowthStage.light),
    ),
    AchievementDef(
      id: 'dream_form',
      title: 'ふしぎな ゆめ',
      description: 'はじめて ゆめのすがたに へんしんする',
      emoji: '🌙',
      reward: 'dream_bell',
      met: (f) => f.dreamed,
    ),
    AchievementDef(
      id: 'affinity_30',
      title: 'なかよし',
      description: 'なかよし度を 30 にする',
      emoji: '💞',
      met: (f) => f.bestAffinity >= 30,
      progress: (f) => _count(f.bestAffinity, 30),
    ),
    AchievementDef(
      id: 'new_species',
      title: 'あたらしい なかま',
      description: 'ちがう種族の子を むかえる',
      emoji: '🥚',
      met: (f) => f.speciesCount >= 2,
      progress: (f) => _count(f.speciesCount, 2),
    ),
    AchievementDef(
      id: 'streak_7',
      title: '7日 つづけて',
      description: '7日間 つづけて歩く',
      emoji: '🔥',
      reward: 'boost_shoes',
      met: (f) => f.bestStreak >= 7,
      progress: (f) => _count(f.bestStreak, 7),
    ),
    // 島のエリアの発見（最初からあるエリアは除く）。それぞれ おみやげバッグ
    for (final a in IslandCatalog.areas)
      if (a.points > 0)
        AchievementDef(
          id: 'area_${a.id}',
          title: '${a.name}を 発見',
          description: '島の「${a.name}」を見つける',
          emoji: '🗺️',
          reward: 'souvenir_bag',
          secret: true,
          met: (f) => f.unlockedAreas.contains(a.id),
        ),
    AchievementDef(
      id: 'materials_10',
      title: 'あつめ上手',
      description: '島の素材を 10 種類 あつめる',
      emoji: '🧺',
      met: (f) => f.materialKinds >= 10,
      progress: (f) => _count(f.materialKinds, 10),
    ),
    AchievementDef(
      id: 'residents_3',
      title: 'にぎやかな島',
      description: '島の住人が 3 匹になる',
      emoji: '🏝️',
      met: (f) => f.residents >= 3,
      progress: (f) => _count(f.residents, 3),
    ),
  ];

  static AchievementDef? byId(String id) {
    for (final a in all) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// いま満たしている達成の ID
  static Set<String> metIds(AchievementFacts f) => {
    for (final a in all)
      if (a.met(f)) a.id,
  };
}

/// 達成した記録（DB の 1 行）
@immutable
class AchievementRecord {
  const AchievementRecord({
    required this.id,
    required this.achievedAt,
    this.reward,
    this.seen = false,
  });
  final String id;
  final String achievedAt;

  /// そのとき足したアイテム（なければ null）
  final String? reward;
  final bool seen;
}
