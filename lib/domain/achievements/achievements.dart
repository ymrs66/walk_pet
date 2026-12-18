import 'package:flutter/foundation.dart';

import '../island/island.dart';
import '../pets/bond.dart';
import '../pets/growth.dart';
import '../pets/species.dart';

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
    this.honor,
    this.available,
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

  /// 達成するともらえる称号（Phase 4j。なければ null）。見た目だけで、効果はない
  final String? honor;

  /// この達成を出してよいか（null はいつでも）。数えられる種族の数で決める：
  /// 公開している種族だけでは達成できない目標や、ほかと同じ条件になる目標を出さない
  final bool Function(int speciesPoolSize)? available;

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
    Set<String>? speciesPool,
  }) : _speciesPool = speciesPool;

  /// 図鑑の記録（DiscoveryKey・素材の discoveryKey）
  final Set<String> discoveries;
  final List<PetFact> pets;
  final Set<String> unlockedAreas;

  /// いちばん長かった連続記録（日）
  final int bestStreak;

  final Set<String>? _speciesPool;

  /// 「◯種族」「全種族」で数える種族（指定がなければ、公開中の種族）
  Set<String> get speciesPool =>
      _speciesPool ?? {for (final s in SpeciesCatalog.released) s.id};

  /// [speciesPool] のうち、迎えたことのある種族の数
  int get pooledSpecies {
    final pool = speciesPool;
    return {
      for (final p in pets)
        if (pool.contains(p.speciesId)) p.speciesId,
    }.length;
  }

  /// 島の素材のうち、図鑑に登録した種類（いまある素材だけ）
  int get islandMaterialKinds => IslandCatalog.materials
      .where((m) => discoveries.contains(IslandCatalog.discoveryKey(m.id)))
      .length;
  int get bestStars => pets.fold(0, (m, p) => p.stars > m ? p.stars : m);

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
    this.stars = 0,
  });
  final String speciesId;
  final GrowthStage stage;
  final int affinity;
  final bool isPartner;

  /// ひかりになったあとの星の数
  final int stars;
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
      honor: 'そだて名人',
      met: (f) => f.reachedStage(GrowthStage.adult),
    ),
    AchievementDef(
      id: 'grow_light',
      title: 'ひかりの すがた',
      description: 'ひかりまで そだてる',
      emoji: '✨',
      honor: 'ひかりの みちびき手',
      met: (f) => f.reachedStage(GrowthStage.light),
    ),
    AchievementDef(
      id: 'dream_form',
      title: 'ふしぎな ゆめ',
      description: 'はじめて ゆめのすがたに へんしんする',
      emoji: '🌙',
      reward: 'dream_bell',
      honor: 'ゆめみる人',
      met: (f) => f.dreamed,
    ),
    AchievementDef(
      id: 'affinity_30',
      title: 'なかよし',
      description: 'なかよし度を 30 にする',
      emoji: '💞',
      honor: 'なかよしさん',
      met: (f) => f.bestAffinity >= 30,
      progress: (f) => _count(f.bestAffinity, 30),
    ),
    // ペットごとの「最高の相棒」の演出とは別。ごほうびはここで 1 回だけ（Phase 6-3c）
    AchievementDef(
      id: 'affinity_max',
      title: '最高の相棒',
      description: 'だれかと なかよし度を 最大（${BondLevel.maxAffinity}）にする',
      emoji: '💝',
      reward: 'lucky_clover',
      honor: '最高の相棒',
      met: (f) => f.bestAffinity >= BondLevel.maxAffinity,
      progress: (f) => _count(f.bestAffinity, BondLevel.maxAffinity),
    ),
    AchievementDef(
      id: 'new_species',
      title: 'あたらしい なかま',
      description: 'ちがう種族の子を むかえる',
      emoji: '🥚',
      met: (f) => f.speciesCount >= 2,
      progress: (f) => _count(f.speciesCount, 2),
    ),
    // ここから Phase 4j（長く続けるほどたまる記録。期限・毎日の義務はない）
    for (final (n, reward, honor) in const [
      (3, 'boost_shoes', 'たまご博士'),
      (5, 'magic_compass', 'いきもの博士'),
    ])
      AchievementDef(
        id: 'species_$n',
        title: '$n種族と くらす',
        description: 'ちがう種族の子を $n種族 むかえる',
        emoji: n == 3 ? '🪺' : '🐾',
        reward: reward,
        honor: honor,
        available: (pool) => pool >= n,
        met: (f) => f.pooledSpecies >= n,
        progress: (f) => _count(f.pooledSpecies, n),
      ),
    AchievementDef(
      id: 'species_all',
      title: '島の みんな だいしゅうごう',
      description: 'いま会える すべての種族を むかえる',
      emoji: '🌏',
      reward: 'lucky_clover',
      honor: '島のともだち',
      // 3 種族・5 種族の目標と同じ条件になるときは出さない。
      // 一度達成したら、あとから種族が増えても取り消さない
      available: (pool) => pool > 3 && pool != 5,
      met: (f) => f.pooledSpecies >= f.speciesPool.length,
      progress: (f) => _count(f.pooledSpecies, f.speciesPool.length),
    ),
    AchievementDef(
      id: 'stars_5',
      title: '五つ星',
      description: 'ひかりの子の 星を 5つ あつめる',
      emoji: '🌟',
      reward: 'dream_bell',
      honor: '星をかぞえる人',
      met: (f) => f.bestStars >= 5,
      progress: (f) => _count(f.bestStars, 5),
    ),
    AchievementDef(
      id: 'streak_7',
      title: '7日 つづけて',
      description: '7日間 つづけて歩く',
      emoji: '🔥',
      reward: 'boost_shoes',
      honor: 'おさんぽ好き',
      met: (f) => f.bestStreak >= 7,
      progress: (f) => _count(f.bestStreak, 7),
    ),
    for (final (n, emoji, reward, honor) in const [
      (14, '👣', 'souvenir_bag', 'あしあとの旅人'),
      (30, '🥾', 'dream_bell', 'てくてく名人'),
      (50, '🚩', null, '道ばたの発見者'),
      (100, '👑', 'lucky_clover', '島いちばんの歩き手'),
    ])
      AchievementDef(
        id: 'streak_$n',
        title: '$n日 つづけて',
        description: '$n日間 つづけて歩く（いちばん長い記録でOK）',
        emoji: emoji,
        reward: reward,
        honor: honor,
        met: (f) => f.bestStreak >= n,
        progress: (f) => _count(f.bestStreak, n),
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
          honor: a.id == 'lighthouse' ? '島の探検家' : null,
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
      id: 'materials_all',
      title: '島の はくぶつかん',
      description: '島の素材を ぜんぶ あつめる',
      emoji: '🏛️',
      reward: 'lucky_clover',
      honor: 'はくぶつかんの館長',
      met: (f) => f.islandMaterialKinds >= IslandCatalog.materials.length,
      progress: (f) =>
          _count(f.islandMaterialKinds, IslandCatalog.materials.length),
    ),
    AchievementDef(
      id: 'residents_3',
      title: 'にぎやかな島',
      description: '島の住人が 3 匹になる',
      emoji: '🏝️',
      met: (f) => f.residents >= 3,
      progress: (f) => _count(f.residents, 3),
    ),
    for (final (n, emoji, reward, honor) in const [
      (5, '🏘️', 'friendship_berry', 'にぎやか島の村長'),
      (10, '🎪', null, '島の大家さん'),
    ])
      AchievementDef(
        id: 'residents_$n',
        title: '住人 $n匹の島',
        description: '島の住人が $n匹になる',
        emoji: emoji,
        reward: reward,
        honor: honor,
        met: (f) => f.residents >= n,
        progress: (f) => _count(f.residents, n),
      ),
  ];

  static AchievementDef? byId(String id) {
    for (final a in all) {
      if (a.id == id) return a;
    }
    return null;
  }

  static bool _available(AchievementDef a, int pool) =>
      a.available?.call(pool) ?? true;

  /// 画面に出す達成。達成ずみ（[done]）は、いまは出さない条件でも残す
  static List<AchievementDef> shown(AchievementFacts f, Set<String> done) {
    final pool = f.speciesPool.length;
    return [
      for (final a in all)
        if (done.contains(a.id) || _available(a, pool)) a,
    ];
  }

  /// いま満たしている達成の ID（出していない達成は認定しない）
  static Set<String> metIds(AchievementFacts f) {
    final pool = f.speciesPool.length;
    return {
      for (final a in all)
        if (_available(a, pool) && a.met(f)) a.id,
    };
  }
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
