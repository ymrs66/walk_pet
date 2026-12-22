import 'dart:ui' show Color, Offset;

import '../pets/bond.dart';
import '../pets/gift_taste.dart';
import '../pets/growth.dart';
import '../pets/personality.dart';

/// あしあと島（Phase 3 簡易版）の決まり。報告書 09 §4.3・33・32・34、報告書 77。
///
/// - **探索ポイント**は島全体で 1 つ（ペットの育成エネルギーとは別）。実際に歩いた歩数
///   （`energy_grants.source = measured`）だけから増える。旧データの累計・移行の補填・
///   開発用の歩数では増えない（[IslandConfig] の値はすべて暫定）。
/// - エリアは探索ポイントで開き、一度開いたエリアは隠れない（DB の `island_areas`）。
/// - 正式なマップ画像・エリアの追加に備え、エリアの位置・色は [IslandArea] に持ち、
///   霧はマップとは別の層で描く（`presentation/screens/island`）。
class IslandConfig {
  const IslandConfig({this.stepsPerSlot = 2000, this.maxSlotsPerDay = 5});

  /// 探索 1 回分に必要な、その日の歩数
  final int stepsPerSlot;

  /// 1 日の探索の上限（住人が何体いても増えない）
  final int maxSlotsPerDay;

  static const current = IslandConfig();

  /// その日の探索の回数（歩数だけで決まる。住人の数では増えない）
  int slotsFor(int steps) =>
      steps <= 0 ? 0 : (steps ~/ stepsPerSlot).clamp(0, maxSlotsPerDay);
}

/// 属性（報告書 32 §3、暫定）
enum IslandElement { hidamari, midori, mizu, kaze, hoshi }

class IslandArea {
  const IslandArea({
    required this.id,
    required this.name,
    required this.points,
    required this.center,
    required this.radius,
    required this.color,
    required this.element,
    required this.materials,
    this.description = '',
  });

  final String id;
  final String name;

  /// 開くのに必要な探索ポイント（島全体の累計、暫定）
  final int points;

  /// マップの中の位置（0〜1、左上が 0）と大きさ（幅に対する割合）
  final Offset center;
  final double radius;

  /// 仮の絵（図形）の色。正式なマップ画像に替えたら使わない
  final Color color;
  final IslandElement element;

  /// 見つかる素材（[IslandMaterial.id]）。最後の 1 つは「めずらしい」素材
  final List<String> materials;
  final String description;
}

/// 探索素材の使い道（Phase 3-3）。食材（`inventory` の foodId）とは別の ID・別の表で持つ
enum MaterialUse {
  /// パートナーと一緒に食べる（なかよし度が増える）
  food,

  /// だれか 1 匹におくる（なかよし度が増える。増え方は相手の好み＝`GiftTastes`）
  gift,

  /// 飾って集めるだけ（図鑑に残る）
  collection;

  String get label => switch (this) {
    MaterialUse.food => 'たべもの',
    MaterialUse.gift => 'おくりもの',
    MaterialUse.collection => 'コレクション',
  };
}

class IslandMaterial {
  const IslandMaterial(
    this.id,
    this.name,
    this.icon,
    this.use,
    this.description, {
    this.value = 0,
    this.rare = false,
  });

  /// 安定した ID（保存・図鑑のキー。変えない）
  final String id;
  final String name;

  /// 仮のアイコン（絵文字）。正式素材ができたら画像に替える
  final String icon;
  final MaterialUse use;
  final String description;

  /// たべもの：増えるなかよし度（暫定）。おくりものは相手の好みで決まる（`GiftTastes`）
  final int value;
  final bool rare;
}

/// 種族の島での得意（報告書 32 §4、Phase 3 簡易版は小さなボーナスだけ）。
/// どの種族がいなくても島は進む（得意は「少し得をする」だけ）
class IslandAbility {
  const IslandAbility({
    required this.name,
    required this.description,
    required this.favoriteArea,
    this.extraCountChance = 0,
    this.rareBonus = 0,
    this.favoriteRareBonus = 0,
    this.preferFood = 0,
    this.preferMaterials = const [],
    this.preferChance = 0,
    this.nightRareBonus = 0,
    this.nightExtraChance = 0,
    this.findTimes = 1,
  });
  final String name;
  final String description;

  /// 好きな場所：住む場所。ここで探索すると、めずらしい素材が少し見つかりやすい
  final String favoriteArea;

  /// たまに 1 つ多く見つける確率（小さな追加報酬）
  final double extraCountChance;

  /// めずらしい素材の確率に足す（どこでも）
  final double rareBonus;

  /// めずらしい素材の確率に足す（好きな場所でだけ）
  final double favoriteRareBonus;

  /// ふつうの素材のうち、たべものを選びやすい（素材の種類が変わる）
  final double preferFood;

  /// ふつうの素材のうち、得意な素材を選びやすい（Phase 4i。量は増えない）
  final List<String> preferMaterials;
  final double preferChance;

  /// **夜の探索**の回（[IslandTime]。ゲームの中の時間帯で、実際に歩いた時刻とは関係ない）で
  /// めずらしい素材の確率・1 つ多く見つける確率に足す
  final double nightRareBonus;
  final double nightExtraChance;

  /// 素材を見つける確率の倍率（Phase 6-3a）。1 つ多く見つける得意がない子の、見つけやすさ
  final double findTimes;
}

/// 探索のゲームの中の時間帯（Phase 4i）。日付と回から決まる（何度計算しても同じ）。
///
/// 夜の探索の得意は、これで判定する。**実際の時刻・実際に歩いた時間帯は使わない**
/// （夜に外を歩くことを求めないため）。ほかの抽選とは別の乱数なので、今までの結果は変わらない
enum IslandTime {
  morning,
  day,
  evening,
  night;

  /// 夜の回は、およそ 3 回に 1 回
  static const _table = [morning, day, day, evening, night, night];

  static IslandTime of(String date, int slot) =>
      _table[_Rng('$date#$slot#time').nextInt(_table.length)];
}

/// 探索のバランス（暫定。報告書 78 §5 で比べた値）
class IslandBalance {
  /// めずらしい素材の基本の確率
  static const baseRare = 0.05;

  /// 好きな場所で足す
  static const favoriteRare = 0.05;

  /// ほかの子が一緒に来る確率
  static const eventChance = 0.25;

  /// 探索の 1 回で「特別な発見」（しあわせのクローバー）がある確率（Phase 4f・暫定）。
  /// 1 日 5 回まで探索できるので、よく歩く人で 1〜2 週間に 1 回くらい
  static const specialFindChance = 0.02;

  /// でこぼこ：まよいこんだ先で、めずらしい物が見つかる確率に足す（必ずではない）
  static const dekobokoRare = 0.25;

  // ---- 素材が見つかるか（Phase 6-3a・暫定。調整はここだけ） ----

  /// 探索 1 回で素材が見つかる基本の確率
  static const baseFind = 0.25;

  /// 好きな場所で探索したとき・なかよしの相手が一緒に来たときの倍率
  static const favoriteFindTimes = 1.1;
  static const nakayoshiFindTimes = 1.2;

  /// いくつ重なっても、これより上がらない
  static const maxFind = 0.5;

  /// 素材が見つかる確率。なかよし度（[BondLevel.findTimes]）は**探索に行った子のものだけ**を使う
  /// （仲間が何匹いても重ならない）
  static double findChance({
    required int affinity,
    double abilityTimes = 1,
    bool atFavorite = false,
    bool withNakayoshi = false,
    double base = baseFind,
  }) {
    // 確認用に「必ず見つかる」「見つからない」を指定したとき
    if (base >= 1 || base <= 0) return base;
    final p =
        base *
        BondLevel.of(affinity).findTimes *
        abilityTimes *
        (atFavorite ? favoriteFindTimes : 1) *
        (withNakayoshi ? nakayoshiFindTimes : 1);
    return p > maxFind ? maxFind : p;
  }

  /// テスト用：[baseFind] の代わりに使う（1 なら必ず見つかる）
  static double? debugBaseFind;
}

/// 一緒に来た子との交流の種類
enum IslandEventKind { nakayoshi, dekoboko, together }

/// 相性（報告書 34 §2、暫定）。成果の差は小さく、でこぼこは「ハプニング」が起きる
enum IslandCompat { nakayoshi, dekoboko }

class IslandCatalog {
  static const areas = <IslandArea>[
    IslandArea(
      id: 'meadow',
      name: 'はじまりの草原',
      points: 0,
      center: Offset(0.40, 0.72),
      radius: 0.22,
      color: Color(0xFFA8D88A),
      element: IslandElement.hidamari,
      materials: ['kinomi_s', 'tane', 'hane', 'clover4'],
      description: 'あしあとの光がはじめて届いた、ひだまりの草原',
    ),
    IslandArea(
      id: 'forest',
      name: 'きのこの森',
      points: 50000,
      center: Offset(0.22, 0.45),
      radius: 0.19,
      color: Color(0xFF6FB07A),
      element: IslandElement.midori,
      materials: ['kinoko', 'happa', 'yakusou', 'kasa_iro'],
      description: 'しっとりした森。かさの色がちがうきのこが生えている',
    ),
    IslandArea(
      id: 'river',
      name: 'せせらぎ川',
      points: 150000,
      center: Offset(0.70, 0.58),
      radius: 0.17,
      color: Color(0xFF8CCBE8),
      element: IslandElement.mizu,
      materials: ['koishi', 'kai', 'ryuboku', 'aoishi'],
      description: 'さらさら流れる小川。まるい小石がたくさん',
    ),
    IslandArea(
      id: 'hill',
      name: 'もふもふの丘',
      points: 300000,
      center: Offset(0.60, 0.30),
      radius: 0.17,
      color: Color(0xFFE9E3B4),
      element: IslandElement.kaze,
      materials: ['watage', 'kisetsu', 'tegami', 'niji_watage'],
      description: 'やわらかい風がふく丘。わたげが空にとんでいく',
    ),
    IslandArea(
      id: 'cape',
      name: '星の岬',
      points: 600000,
      center: Offset(0.80, 0.21),
      radius: 0.13,
      color: Color(0xFFB7A8E0),
      element: IslandElement.hoshi,
      materials: ['hoshi_kakera', 'yakousou', 'hotaru', 'nagareboshi'],
      description: '夜になると、星のかけらが落ちてくる岬',
    ),
    IslandArea(
      id: 'lighthouse',
      name: '島の灯台',
      points: 1000000,
      center: Offset(0.30, 0.16),
      radius: 0.12,
      color: Color(0xFFF2C6A0),
      element: IslandElement.mizu,
      materials: ['bin', 'chizu_kire', 'kaigara', 'furui_chizu'],
      description: '島をぜんぶ見わたせる灯台。古い地図がしまってある',
    ),
  ];

  static const _f = MaterialUse.food;
  static const _g = MaterialUse.gift;
  static const _c = MaterialUse.collection;

  /// 探索素材（ID は保存・図鑑のキー。変えない）。数値はすべて暫定
  static const materials = <IslandMaterial>[
    IslandMaterial(
      'kinomi_s',
      'ちいさなきのみ',
      '🫐',
      _f,
      '草のかげになる、あまずっぱい実',
      value: 2,
    ),
    IslandMaterial('tane', 'たね', '🌱', _c, 'なんの花のたねかは、まだわからない'),
    IslandMaterial('hane', 'ふわふわの羽', '🪶', _g, '鳥の子がよろこぶ、やわらかい羽'),
    IslandMaterial(
      'clover4',
      'よつばのクローバー',
      '🍀',
      _g,
      'もらうと、いいことがありそう',
      rare: true,
    ),
    IslandMaterial('kinoko', 'きのこ', '🍄', _f, '森でとれた、まるいきのこ', value: 2),
    IslandMaterial('happa', 'はっぱ', '🍃', _g, 'かたちのきれいな、おおきな葉'),
    IslandMaterial('yakusou', 'やくそう', '🌿', _f, 'すこし苦いけれど、元気が出る', value: 3),
    IslandMaterial(
      'kasa_iro',
      'いろちがいのかさ',
      '🎨',
      _c,
      'めったに見つからない、色のちがうかさ',
      rare: true,
    ),
    IslandMaterial('koishi', 'まるい小石', '🪨', _c, '川でみがかれた、つるつるの石'),
    IslandMaterial('kai', 'かわ貝', '🐚', _g, '耳にあてると、川の音がする'),
    IslandMaterial('ryuboku', 'りゅうぼく', '🪵', _c, '流れついた、ふしぎなかたちの木'),
    IslandMaterial('aoishi', 'あおい石', '💎', _g, '水の色をした、すきとおった石', rare: true),
    IslandMaterial('watage', 'わたげ', '☁️', _c, 'ふーっとふくと、空へとんでいく'),
    IslandMaterial('kisetsu', 'きせつの花びら', '🌸', _g, 'いまの季節に咲く花の花びら'),
    IslandMaterial('tegami', 'かぜの手紙', '✉️', _g, 'だれかが風にのせた、短い手紙'),
    IslandMaterial(
      'niji_watage',
      'にじいろのわたげ',
      '🌈',
      _c,
      'ひかりの角度で色が変わる',
      rare: true,
    ),
    IslandMaterial('hoshi_kakera', '星のかけら', '⭐', _c, 'ぽうっと光る、小さなかけら'),
    IslandMaterial('yakousou', 'やこうそう', '🌙', _f, '夜に光る草。ほんのりあまい', value: 3),
    IslandMaterial('hotaru', 'ほたるの光', '✨', _g, 'びんにつめた、やさしい光'),
    IslandMaterial(
      'nagareboshi',
      'ながれぼしのかけら',
      '🌠',
      _c,
      'ねがいごとが入っているらしい',
      rare: true,
    ),
    IslandMaterial('bin', 'ガラスびん', '🍶', _c, '中に砂がすこし入っている'),
    IslandMaterial('chizu_kire', '地図のきれはし', '🗺️', _c, 'どこかの地図のかけら'),
    IslandMaterial('kaigara', 'うみの貝がら', '🦪', _g, '海のにおいがする貝がら'),
    IslandMaterial(
      'furui_chizu',
      'ふるい地図',
      '📜',
      _c,
      '島のむかしの地図。知らない場所がのっている',
      rare: true,
    ),
  ];

  /// 初期の 3 種族と、Phase 4i の 8 種族（暫定）。
  /// 新しい 8 種族の得意は、初期 3 種族より有利にならない範囲にする（テストで確かめる）
  static const abilities = <String, IslandAbility>{
    'sanpodori': IslandAbility(
      name: 'くいしんぼうの鼻',
      description: '食べられる物をかぎつけて、たまに 1 つ多く見つける',
      favoriteArea: 'meadow',
      extraCountChance: 0.25,
      preferFood: 0.5,
    ),
    'ashipo': IslandAbility(
      name: 'あしあと探し',
      description: 'あしあとをたどって、めずらしい物を見つけやすい',
      favoriteArea: 'meadow',
      rareBonus: 0.10,
      findTimes: 1.1,
    ),
    'arukinoko': IslandAbility(
      name: 'もりのはかせ',
      description: '森ではとくに、めずらしい物を見つけやすい',
      favoriteArea: 'forest',
      favoriteRareBonus: 0.20,
      findTimes: 1.1,
    ),
    'pokke': IslandAbility(
      name: 'はいたつ上手',
      description: 'ポケットにしまって、たまに 1 つ多く おみやげを持ち帰る',
      favoriteArea: 'hill',
      extraCountChance: 0.25,
    ),
    'koromichi': IslandAbility(
      name: 'みがきの石',
      description: '石やきらきらした物を見つけやすい。川ではとくに、めずらしい石も',
      favoriteArea: 'river',
      favoriteRareBonus: 0.10,
      preferMaterials: ['koishi', 'hoshi_kakera'],
      preferChance: 0.5,
    ),
    'mofuashi': IslandAbility(
      name: 'きせつの風',
      description: '季節の花びらや葉っぱを見つけやすく、たまに 1 つ多い',
      favoriteArea: 'hill',
      extraCountChance: 0.10,
      preferMaterials: ['kisetsu', 'happa', 'tane'],
      preferChance: 0.5,
    ),
    'yomichiboshi': IslandAbility(
      name: 'よみちのあかり',
      description: '夜の探索がとくい。めずらしい物や、1 つ多い おみやげを見つけることがある',
      favoriteArea: 'cape',
      nightRareBonus: 0.10,
      nightExtraChance: 0.25,
    ),
    'chizurin': IslandAbility(
      name: 'ちずづくり',
      description: '地図をたよりに、めずらしい物を見つけやすい。地図のかけらもとくい',
      favoriteArea: 'lighthouse',
      rareBonus: 0.08,
      preferMaterials: ['chizu_kire'],
      preferChance: 0.5,
    ),
    'fairy': IslandAbility(
      name: 'はなのまほう',
      description: '花や草を見つけやすく、たまに 1 つ多い',
      favoriteArea: 'forest',
      extraCountChance: 0.10,
      preferMaterials: ['tane', 'happa', 'yakusou', 'kisetsu', 'yakousou'],
      preferChance: 0.5,
    ),
    'werewolf': IslandAbility(
      name: 'よるのはな',
      description: '夜の探索で、めずらしい物をかぎつける',
      favoriteArea: 'cape',
      nightRareBonus: 0.20,
    ),
    'dwarf': IslandAbility(
      name: 'ものづくり',
      description: '石や、道具になりそうな物を見つけやすく、たまに 1 つ多い',
      favoriteArea: 'river',
      extraCountChance: 0.10,
      preferMaterials: ['koishi', 'ryuboku', 'bin', 'hoshi_kakera'],
      preferChance: 0.5,
    ),
  };

  /// 相性（報告書 34 §3。初期 3 種族の分を先に。あるきのこ × さんぽどりは暫定の追加案）
  static const compat = <(String, String), IslandCompat>{
    ('sanpodori', 'ashipo'): IslandCompat.nakayoshi,
    ('arukinoko', 'sanpodori'): IslandCompat.dekoboko,
    // ここから Phase 4i（報告書 34 §3 の案。どの種族にも 1 つ以上の相手がいる）
    ('yomichiboshi', 'werewolf'): IslandCompat.nakayoshi,
    ('arukinoko', 'fairy'): IslandCompat.nakayoshi,
    ('koromichi', 'dwarf'): IslandCompat.nakayoshi,
    ('mofuashi', 'pokke'): IslandCompat.nakayoshi,
    ('chizurin', 'ashipo'): IslandCompat.nakayoshi,
    ('chizurin', 'werewolf'): IslandCompat.nakayoshi,
    ('yomichiboshi', 'sanpodori'): IslandCompat.dekoboko,
    ('koromichi', 'ashipo'): IslandCompat.dekoboko,
    ('mofuashi', 'yomichiboshi'): IslandCompat.dekoboko,
    ('werewolf', 'pokke'): IslandCompat.dekoboko,
    ('fairy', 'dwarf'): IslandCompat.dekoboko,
    ('arukinoko', 'chizurin'): IslandCompat.dekoboko,
  };

  static IslandArea area(String id) => areas.firstWhere((a) => a.id == id);
  static IslandMaterial material(String id) =>
      materials.firstWhere((m) => m.id == id);
  static IslandMaterial? materialOrNull(String id) {
    for (final m in materials) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// 素材の図鑑のキー（`discoveries`）
  static String discoveryKey(String materialId) => 'material:$materialId';

  static IslandCompat? compatOf(String a, String b) =>
      compat[(a, b)] ?? compat[(b, a)];

  /// 好きな場所。決まっていない種族は草原
  static String favoriteArea(String speciesId) =>
      abilities[speciesId]?.favoriteArea ?? areas.first.id;
}

/// 島の状態（表示用）
class IslandState {
  const IslandState({
    this.points = 0,
    this.unlocked = const {'meadow'},
    this.unseen = const [],
    this.notified = const {},
  });

  /// 島全体の探索ポイント（累計）
  final int points;

  /// 開いたエリア（一度開いたら隠れない）
  final Set<String> unlocked;

  /// 開いたけれど、まだ発見の演出を見ていないエリア（開いた順）
  final List<String> unseen;

  /// 見つかったことを画面の上のお知らせで伝えたエリア（Phase 6-3d）
  final Set<String> notified;

  /// 開いたけれど、演出もお知らせもまだのエリア
  List<String> get unannounced => [
    for (final id in unseen)
      if (!notified.contains(id)) id,
  ];

  /// 次に開くエリア（すべて開いていれば null）
  IslandArea? get next {
    for (final a in IslandCatalog.areas) {
      if (!unlocked.contains(a.id)) return a;
    }
    return null;
  }

  /// 次の発見までの残り
  int? get toNext {
    final n = next;
    return n == null ? null : (n.points - points).clamp(0, n.points);
  }

  int get foundCount => unlocked.length;
  int get totalCount => IslandCatalog.areas.length;
}

class IslandRules {
  /// 探索ポイントで新しく開くエリア（開いた順）。すでに開いたエリアは返さない
  static List<String> newlyUnlocked(int points, Set<String> unlocked) => [
    for (final a in IslandCatalog.areas)
      if (a.points <= points && !unlocked.contains(a.id)) a.id,
  ];

  /// 住人のいる場所：好きな場所が開いていればそこ、まだなら草原
  static String homeArea(String speciesId, Set<String> unlocked) {
    final fav = IslandCatalog.favoriteArea(speciesId);
    return unlocked.contains(fav) ? fav : IslandCatalog.areas.first.id;
  }
}

// -----------------------------------------------------------------------------
// 探索（Phase 3-2：結果は DB の `island_finds` に保存して受け取る。報告書 78）

class IslandExplorer {
  const IslandExplorer({
    required this.id,
    required this.name,
    required this.speciesId,
    required this.stage,
    this.affinity = 0,
  });
  final String id;
  final String name;
  final String speciesId;
  final GrowthStage stage;

  /// なかよし度（Phase 6-3c：素材の見つけやすさが少し変わる）
  final int affinity;

  /// たまごは探索に出ない
  bool get canExplore => stage != GrowthStage.egg;
}

class ExplorationFind {
  const ExplorationFind({
    required this.slot,
    required this.areaId,
    required this.explorerId,
    required this.explorerName,
    required this.speciesId,
    required this.materialId,
    required this.count,
    required this.story,
    this.partnerId,
    this.partnerName,
    this.eventKind,
    this.event,
    this.abilityUsed = false,
    this.rareBoosted = false,
    this.extraByItem = 0,
    this.giftItem,
  });
  final int slot;
  final String areaId;
  final String explorerId;
  final String explorerName;
  final String speciesId;

  /// 見つけた素材。見つからなかった回は空（[found]）で、[count] は 0
  final String materialId;
  final int count;

  /// その回のできごと（短い文。保存して、あとから変えない）
  final String story;

  /// 一緒に行った子（交流があったとき）
  final String? partnerId;
  final String? partnerName;
  final IslandEventKind? eventKind;

  /// 交流のひとこと（なければ null）
  final String? event;

  /// 種族の得意がはたらいた
  final bool abilityUsed;

  /// めずらしい物が出やすくなるアイテム（しあわせのクローバー）が効いた回
  final bool rareBoosted;

  /// 素材を増やすアイテム（おみやげバッグ）で増えた数（[count] に含む）
  final int extraByItem;

  /// 特別な発見（Phase 4f）。素材が見つかったかどうかとは別の抽選
  final String? giftItem;

  bool get found => materialId.isNotEmpty;
  bool get rare => IslandCatalog.materialOrNull(materialId)?.rare ?? false;
}

class IslandExploration {
  /// その日の探索の結果（[fromSlot] 回目から）。何度計算しても同じ（日付と回数から決まる乱数）。
  ///
  /// - 回数は歩数だけで決まり、上限がある（住人が増えても量は増えない）。
  /// - 誰が行くか・何が見つかるかは、住人の得意・好きな場所・相性で少し変わる。
  /// - 健康データ（歩数）は回数を決めるだけ。広告の表示の条件には使わない。
  /// - 保存した結果はあとから計算し直さない（住人・エリアが変わっても過去は変わらない）。
  static List<ExplorationFind> explore({
    required String date,
    required int steps,
    required Set<String> unlocked,
    required List<IslandExplorer> explorers,
    int fromSlot = 0,
    double eventChance = IslandBalance.eventChance,
    IslandConfig config = IslandConfig.current,
    int rareBoostSlots = 0,
    double rareBoost = 0,
    int extraSlots = 0,
    int extraCount = 0,
    double? baseFind,
    double giftChance = IslandBalance.specialFindChance,
  }) {
    final findBase =
        baseFind ?? IslandBalance.debugBaseFind ?? IslandBalance.baseFind;
    final team = explorers.where((e) => e.canExplore).toList();
    final areas = IslandCatalog.areas
        .where((a) => unlocked.contains(a.id))
        .toList();
    if (team.isEmpty || areas.isEmpty) return const [];
    final out = <ExplorationFind>[];
    // この呼び出しで素材が見つかった回数。どうぐの効果はこれで数える（見つからない回では減らない）
    var foundRuns = 0;
    for (var slot = fromSlot; slot < config.slotsFor(steps); slot++) {
      // アイテムの効果（Phase 4d）：この呼び出しで素材が見つかった回の先頭から。
      // 乱数の引き方は変えない（効果があってもなくても、同じ回の担当・エリアは同じ）
      final boost = foundRuns < rareBoostSlots ? rareBoost : 0.0;
      final bag = foundRuns < extraSlots ? extraCount : 0;
      final r = _Rng('$date#$slot');
      final area = areas[r.nextInt(areas.length)];
      // その場所が好きな子がいれば、その子が行きやすい
      final fans = team
          .where((e) => IslandCatalog.favoriteArea(e.speciesId) == area.id)
          .toList();
      final who = fans.isNotEmpty && r.next() < 0.7
          ? fans[r.nextInt(fans.length)]
          : team[r.nextInt(team.length)];
      final ability = IslandCatalog.abilities[who.speciesId];
      final atFavorite = IslandCatalog.favoriteArea(who.speciesId) == area.id;
      // 夜の探索の得意（Phase 4i）。乱数の引き方は変えない（得意のない種族の結果は同じ）
      final night = IslandTime.of(date, slot) == IslandTime.night;
      var abilityUsed = false;
      var nightUsed = false;
      var count = 1;
      final extraRoll = r.next();
      final extraChance = ability?.extraCountChance ?? 0;
      if (extraRoll <
          extraChance + (night ? ability?.nightExtraChance ?? 0 : 0)) {
        count += 1;
        abilityUsed = true;
        nightUsed = extraRoll >= extraChance;
      }

      // 交流：ほかの子が一緒に来ることがある（相性で少しだけ変わる。減ることはない）
      IslandExplorer? mate;
      IslandEventKind? kind;
      var eventRare = 0.0;
      final others = team.where((e) => e.id != who.id).toList();
      if (others.isNotEmpty && r.next() < eventChance) {
        mate = others[r.nextInt(others.length)];
        switch (IslandCatalog.compatOf(who.speciesId, mate.speciesId)) {
          case IslandCompat.nakayoshi:
            kind = IslandEventKind.nakayoshi;
            count += 1;
          case IslandCompat.dekoboko:
            kind = IslandEventKind.dekoboko;
            eventRare = IslandBalance.dekobokoRare;
          case null:
            kind = IslandEventKind.together;
        }
      }

      // 見つかったか（Phase 6-3a）。ほかの抽選とは別の乱数なので、担当・エリア・
      // 「見つかったら何が出るか」は今までと同じ。日付と回で決まり、何度計算しても変わらない
      final chance = IslandBalance.findChance(
        affinity: who.affinity,
        abilityTimes: ability?.findTimes ?? 1,
        atFavorite: atFavorite,
        withNakayoshi: kind == IslandEventKind.nakayoshi,
        base: findBase,
      );
      final gift = IslandGift.roll(date, slot, chance: giftChance);
      if (_Rng('$date#$slot#found').next() >= chance) {
        out.add(
          ExplorationFind(
            slot: slot,
            areaId: area.id,
            explorerId: who.id,
            explorerName: who.name,
            speciesId: who.speciesId,
            materialId: '',
            count: 0,
            partnerId: mate?.id,
            partnerName: mate?.name,
            eventKind: kind,
            giftItem: gift,
            story: IslandStory.quiet(
              area: area,
              name: who.name,
              speciesId: who.speciesId,
              seed: '$date#$slot',
              mate: mate?.name,
              gift: gift != null,
            ),
          ),
        );
        continue;
      }
      final boosted = foundRuns < rareBoostSlots;
      foundRuns++;

      // めずらしい物：[0, 基本) はたまたま、[基本, +でこぼこ) はまよいこんだ先、その先は得意のおかげ
      final base =
          IslandBalance.baseRare +
          (atFavorite ? IslandBalance.favoriteRare : 0);
      final skill =
          (ability?.rareBonus ?? 0) +
          (atFavorite ? ability?.favoriteRareBonus ?? 0 : 0) +
          (night ? ability?.nightRareBonus ?? 0 : 0);
      final roll = r.next();
      final rares = area.materials
          .where((m) => IslandCatalog.material(m).rare)
          .toList();
      var normals = area.materials
          .where((m) => !IslandCatalog.material(m).rare)
          .toList();
      final String material;
      var lostWay = false;
      if (rares.isNotEmpty && roll < base + eventRare + skill + boost) {
        material = rares.first;
        lostWay = roll >= base && roll < base + eventRare;
        if (roll >= base + eventRare && roll < base + eventRare + skill) {
          abilityUsed = true;
          nightUsed =
              nightUsed || (night && (ability?.nightRareBonus ?? 0) > 0);
        }
      } else {
        final foods = normals
            .where((m) => IslandCatalog.material(m).use == MaterialUse.food)
            .toList();
        if (foods.isNotEmpty && r.next() < (ability?.preferFood ?? 0)) {
          normals = foods;
          abilityUsed = true;
        }
        // 得意な素材（書いていない種族では乱数を引かない＝今までの結果は変わらない）
        final liked = [
          for (final m in normals)
            if (ability?.preferMaterials.contains(m) ?? false) m,
        ];
        if (liked.isNotEmpty &&
            liked.length < normals.length &&
            r.next() < ability!.preferChance) {
          normals = liked;
          abilityUsed = true;
        }
        material = normals[r.nextInt(normals.length)];
      }
      count += bag;
      final m = IslandCatalog.material(material);
      final event = mate == null
          ? null
          : IslandStory.event(kind!, who.name, mate.name, lostWay: lostWay);
      out.add(
        ExplorationFind(
          slot: slot,
          areaId: area.id,
          explorerId: who.id,
          explorerName: who.name,
          speciesId: who.speciesId,
          materialId: material,
          count: count,
          partnerId: mate?.id,
          partnerName: mate?.name,
          eventKind: kind,
          event: event,
          abilityUsed: abilityUsed,
          rareBoosted: boosted,
          extraByItem: bag,
          giftItem: gift,
          story: IslandStory.compose(
            area: area,
            name: who.name,
            material: m,
            count: count,
            ability: abilityUsed ? ability?.name : null,
            night: nightUsed,
            event: event,
            variant: r.nextInt(3),
          ),
        ),
      );
    }
    return out;
  }
}

/// 島のできごとの短い文（ペットが島で暮らしているように）
class IslandStory {
  static const _leads = <String, List<String>>{
    'meadow': ['ひなたぼっこのついでに', '草のあいだをかきわけて', 'ちょうちょを追いかけていたら'],
    'forest': ['きのこのかげをのぞいて', '森の小道をてくてく歩いて', '木の根っこをまたいだら'],
    'river': ['川べりをてくてく歩いて', '水の音を聞きながら', '小石をとびこえたら'],
    'hill': ['かぜにふかれながら', '丘のてっぺんでひと休みしたら', 'わたげを追いかけて'],
    'cape': ['星をながめていたら', '夜の岬をそっと歩いて', '流れ星にお願いしたら'],
    'lighthouse': ['灯台の階段をのぼって', '海をながめていたら', '古い木箱をのぞいたら'],
  };

  static String compose({
    required IslandArea area,
    required String name,
    required IslandMaterial material,
    required int count,
    required int variant,
    String? ability,
    bool night = false,
    String? event,
  }) {
    final leads = _leads[area.id] ?? const ['島を歩いて'];
    final lead = leads[variant % leads.length];
    final found = material.rare
        ? '${material.name}を見つけた！'
        : '${material.name}を$countこ見つけた';
    final rareCount = material.rare && count > 1 ? '（$countこ）' : '';
    return [
      '$nameは${area.name}へ。$lead、$found$rareCount',
      if (ability != null) '${night ? '夜の探索で、' : ''}「$ability」がはたらいた！',
      ?event,
    ].join('\n');
  }

  /// 素材が見つからなかった回（Phase 6-3a）。失敗ではなく、その子の 1 日として話す。
  /// 場所・種族・性格のことばから、日付と回で 1 つ選ぶ
  static String quiet({
    required IslandArea area,
    required String name,
    required String speciesId,
    required String seed,
    String? mate,
    bool gift = false,
  }) {
    final rng = _Rng('$seed#quiet');
    final head = '$nameは${area.name}へ。';
    if (gift) return '$head\n帰り道で、足もとに なにかが きらりと 光っていた！';
    final lines = mate != null
        ? ['$mateと いっしょに お散歩してきたよ', '$mateと おしゃべりしてたら、もう こんな時間！']
        : [
            ...?_quietAreas[area.id],
            ...?_quietSpecies[speciesId],
            ...?_quietMoods[Personalities.of(speciesId)],
            ..._quietCommon,
          ];
    return '$head\n「${lines[rng.nextInt(lines.length)]}」';
  }

  static const _quietCommon = [
    'きょうは何も見つからなかった。また探しにいくね',
    'のんびり歩いてきたよ。いい風だったなあ',
  ];
  static const _quietAreas = <String, List<String>>{
    'meadow': ['おひさまの下で お昼寝してきたよ', 'きれいなお花が咲いていたよ'],
    'forest': ['木もれびが きらきらしてたよ', '小鳥のうたを 聞いてきたよ'],
    'river': ['小川の水、つめたくて 気持ちよかった', 'おさかなが はねるのを 見たよ'],
    'hill': ['雲が ひつじみたいな形だったよ', '丘のてっぺんで 深呼吸してきたよ'],
    'cape': ['星を いっぱい数えてきたよ', '波の音を 聞いてきたよ'],
    'lighthouse': ['灯台の上から 島をながめてきたよ', '海の向こうに 船が見えたよ'],
  };
  static const _quietSpecies = <String, List<String>>{
    'sanpodori': ['いいにおいを追いかけてたら、ぐるっと一周してきちゃった', 'ちょうちょと かけっこしたよ！'],
    'ashipo': ['だれかの足あとを ずーっと たどってきたよ', 'きみに お話ししたくて、早く帰ってきちゃった'],
    'arukinoko': ['……しっとりした木かげで、ひとやすみ〜', '……こけの ベッド、ふかふかだったよ〜'],
  };
  static const _quietMoods = <Personality, List<String>>{
    Personality.friendly: ['新しい お友達ができたよ！'],
    Personality.clingy: ['つぎは いっしょに行こうね'],
    Personality.easygoing: ['ぼーっとしてたら、夕方になってた〜'],
    Personality.shy: ['……しずかな ばしょを 見つけたの'],
    Personality.wary: ['……みまわり、いじょうなし'],
    Personality.cool: ['……いい けしきだった'],
    Personality.fickle: ['きょうは 探しものの気分じゃなかったの〜'],
  };

  static String event(
    IslandEventKind kind,
    String who,
    String mate, {
    required bool lostWay,
  }) => switch (kind) {
    IslandEventKind.nakayoshi => '$mateといっしょに、なかよく探して いつもより多く見つけた。',
    IslandEventKind.dekoboko =>
      lostWay
          ? '$mateと道のことで言い合いに…。でも、まよいこんだ先で めずらしい物を見つけた。'
          : '$mateと道のことで言い合いに…。帰り道には、なぜか 歩くテンポがそろっていた。',
    IslandEventKind.together => '$mateも とちゅうまでついてきた。',
  };
}

/// 住人とのおしゃべり（Phase 3-4、暫定）。日付とペットで決まる
class IslandTalk {
  static const _bySpecies = <String, List<String>>{
    'sanpodori': [
      'おなかすいたなあ。草原にきのみ、あったよ！',
      'あさのおさんぽ、気持ちよかった！',
      'くんくん…どこかで、いいにおいがする',
    ],
    'ashipo': [
      'きょうもあしあと、いっぱい見つけたよ',
      'ねえねえ、あの足あと、だれのだと思う？',
      'ゆっくり歩くと、いろんな物が見えるんだ',
    ],
    'arukinoko': [
      '森はね、しっとりしてて落ちつくの',
      'このかさの色、きょうはちょっとちがうでしょ',
      'ふふ…森のことなら、まかせて',
    ],
    'pokke': [
      'おとどけものです！ ……なんてね',
      'ポケットのなか、あったかいよ。はいってみる？',
      'きょうは だれに おみやげを とどけようかな',
    ],
    'koromichi': ['……ころ', '……つるつるに なってきた、でしょ', '……ここ、すわり ごこち いい'],
    'mofuashi': ['かぜが つめたい〜。くっついて いい？', 'きせつの においが するね', 'もふもふ、さわる？'],
    'yomichiboshi': ['……あかり、つけておくね', 'しってる？ 星にも なまえが あるんだよ', '……ひるまは、すこし まぶしい'],
    'chizurin': [
      'ここの みち、ちずに かいておくね',
      'きたは あっち。……うん、あってる',
      'まっすぐな せんが ひけると、うれしい',
    ],
    'fairy': ['ふふっ、うしろに はなびら ついてるよ', 'いたずら してないよ？ ……まだ', 'きれいな もの、みーつけた！'],
    'werewolf': [
      '……いま、おおきな おと しなかった？',
      'よるの みまわりは、まかせて……たぶん',
      '……いっしょに いてくれると、こわくない',
    ],
    'dwarf': [
      'むかしむかし、この島にはね……つづき、きく？',
      'その道具、なおしてあげようか！',
      'かたづけると、きもちも すっきり するよ',
    ],
  };
  static const _common = ['島の風、気持ちいいね', 'また島のお話、聞かせてね', 'きょうはどこまで歩いたの？'];

  static String line(String speciesId, String petId, String date) {
    final lines = [...?_bySpecies[speciesId], ..._common];
    return lines[_Rng('$date#$petId#talk').nextInt(lines.length)];
  }

  /// 相性のひとこと（なかよし・でこぼこの相手がいるとき）
  static String? about(String speciesId, String mateSpecies, String mateName) =>
      switch (IslandCatalog.compatOf(speciesId, mateSpecies)) {
        IslandCompat.nakayoshi => '$mateNameとは、いっしょに探すと楽しいんだ',
        IslandCompat.dekoboko => '$mateNameとは、よく道のことで言い合いになるけど…きらいじゃないよ',
        null => null,
      };
}

/// 保存した探索の結果（島のできごと）
class IslandFindRecord {
  const IslandFindRecord({
    required this.date,
    required this.slot,
    required this.areaId,
    required this.petId,
    required this.petName,
    required this.speciesId,
    required this.materialId,
    required this.count,
    required this.story,
    required this.claimed,
    this.mateName,
    this.eventKind,
    this.abilityUsed = false,
    this.boost,
    this.giftItem,
    this.treasureId,
    this.notified = true,
  });
  final String date;
  final int slot;
  final String areaId;
  final String petId;
  final String petName;
  final String speciesId;
  final String materialId;
  final int count;
  final String story;
  final bool claimed;
  final String? mateName;
  final IslandEventKind? eventKind;
  final bool abilityUsed;

  /// この回に効いたアイテムの ID（カンマ区切り。なければ null）
  final String? boost;

  /// 特別な発見でもらえる特殊アイテムの ID（なければ null）
  final String? giftItem;

  /// この回に見つけたたからもの（Ver.2.1。`Collection.treasures` の ID。なければ null）
  final String? treasureId;

  /// 発見のお知らせを出した（受け取ったかどうか [claimed] とは別。Phase 6-3d）
  final bool notified;

  /// 素材が見つかった（見つからなかった回の [materialId] は空・[count] は 0）
  bool get found => materialId.isNotEmpty;

  /// まだ受け取れる物がある
  bool get claimable =>
      !claimed && (found || giftItem != null || treasureId != null);
}

/// 受け取った結果（受け取りの表示用）
class IslandClaim {
  const IslandClaim({
    this.items = const {},
    this.newMaterials = const [],
    this.specialItems = const {},
    this.treasures = const {},
    this.newTreasures = const [],
  });
  final Map<String, int> items;

  /// 見つけたたからもの（ID → 出会った回数。Ver.2.1）と、そのうち はじめての物
  final Map<String, int> treasures;
  final List<String> newTreasures;

  /// 特別な発見でもらった特殊アイテム（Phase 4f）
  final Map<String, int> specialItems;

  /// はじめて手に入れた（図鑑に登録した）素材
  final List<String> newMaterials;
  bool get isEmpty =>
      items.isEmpty && specialItems.isEmpty && treasures.isEmpty;
}

/// 素材を使った結果
class IslandUseResult {
  const IslandUseResult({
    required this.gained,
    this.taste,
    this.firstTime = false,
    this.refused,
  });
  final int gained;

  /// おなかいっぱいで断ったときのひとこと（素材は減っていない。Phase 4o）
  final String? refused;

  /// おくりものの好み（たべものは null。Phase 6-3b）
  final GiftTaste? taste;

  /// この種族におくるのは初めて（好みがわかった）
  final bool firstTime;
}

/// 探索中の「特別な発見」（Phase 4f）。
/// 日付と回から決まる（同じ回を何度計算しても同じ）。ほかの抽選（素材・できごと）とは別の乱数なので、
/// これを足しても今までの結果は変わらない
class IslandGift {
  static const itemId = 'lucky_clover';

  static String? roll(
    String date,
    int slot, {
    double chance = IslandBalance.specialFindChance,
  }) => _Rng('$date#$slot#gift').next() < chance ? itemId : null;
}

/// 島の探索と同じ乱数（ゆめのちから用。`lib/domain/collection`）
class StableRandom extends _Rng {
  StableRandom(super.seed);
}

/// 端末・版で変わらない、文字列から決まる乱数（FNV-1a ＋ xorshift）
class _Rng {
  _Rng(String seed) {
    var h = 0x811c9dc5;
    for (final c in seed.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
    }
    _s = h == 0 ? 1 : h;
  }
  late int _s;

  double next() {
    _s ^= (_s << 13) & 0xFFFFFFFF;
    _s ^= _s >> 17;
    _s ^= (_s << 5) & 0xFFFFFFFF;
    _s &= 0xFFFFFFFF;
    return _s / 0x100000000;
  }

  int nextInt(int n) => (next() * n).floor().clamp(0, n - 1);
}
