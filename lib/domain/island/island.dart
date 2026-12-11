import 'dart:ui' show Color, Offset;

import '../pets/growth.dart';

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

class IslandMaterial {
  const IslandMaterial(this.id, this.name, this.icon, {this.rare = false});
  final String id;
  final String name;

  /// 仮のアイコン（絵文字）。正式素材ができたら画像に替える
  final String icon;
  final bool rare;
}

/// 種族の島での得意（報告書 32 §4、Phase 3 簡易版は小さなボーナスだけ）
class IslandAbility {
  const IslandAbility({
    required this.name,
    required this.description,
    required this.favoriteArea,
    this.extraCountChance = 0,
    this.rareBonus = 0,
  });
  final String name;
  final String description;

  /// 好きな場所：ここで探索すると、めずらしい素材が少し見つかりやすい
  final String favoriteArea;

  /// たまに 1 つ多く見つける確率
  final double extraCountChance;

  /// めずらしい素材の確率に足す
  final double rareBonus;
}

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

  static const materials = <IslandMaterial>[
    IslandMaterial('kinomi_s', 'ちいさなきのみ', '🫐'),
    IslandMaterial('tane', 'たね', '🌱'),
    IslandMaterial('hane', 'ふわふわの羽', '🪶'),
    IslandMaterial('clover4', 'よつばのクローバー', '🍀', rare: true),
    IslandMaterial('kinoko', 'きのこ', '🍄'),
    IslandMaterial('happa', 'はっぱ', '🍃'),
    IslandMaterial('yakusou', 'やくそう', '🌿'),
    IslandMaterial('kasa_iro', 'いろちがいのかさ', '🎨', rare: true),
    IslandMaterial('koishi', 'まるい小石', '🪨'),
    IslandMaterial('kai', 'かわ貝', '🐚'),
    IslandMaterial('ryuboku', 'りゅうぼく', '🪵'),
    IslandMaterial('aoishi', 'あおい石', '💎', rare: true),
    IslandMaterial('watage', 'わたげ', '☁️'),
    IslandMaterial('kisetsu', 'きせつの花びら', '🌸'),
    IslandMaterial('tegami', 'かぜの手紙', '✉️'),
    IslandMaterial('niji_watage', 'にじいろのわたげ', '🌈', rare: true),
    IslandMaterial('hoshi_kakera', '星のかけら', '⭐'),
    IslandMaterial('yakousou', 'やこうそう', '🌙'),
    IslandMaterial('hotaru', 'ほたるの光', '✨'),
    IslandMaterial('nagareboshi', 'ながれぼしのかけら', '🌠', rare: true),
    IslandMaterial('bin', 'ガラスびん', '🍶'),
    IslandMaterial('chizu_kire', '地図のきれはし', '🗺️'),
    IslandMaterial('kaigara', 'うみの貝がら', '🐚'),
    IslandMaterial('furui_chizu', 'ふるい地図', '📜', rare: true),
  ];

  /// 初期の 3 種族から。ほかの種族は好きな場所だけ決め、ボーナスなし（あとで足す）
  static const abilities = <String, IslandAbility>{
    'sanpodori': IslandAbility(
      name: 'くいしんぼうの鼻',
      description: 'たまに 1 つ多く見つける',
      favoriteArea: 'meadow',
      extraCountChance: 0.3,
    ),
    'ashipo': IslandAbility(
      name: 'あしあと探し',
      description: 'めずらしい物を見つけやすい',
      favoriteArea: 'meadow',
      rareBonus: 0.10,
    ),
    'arukinoko': IslandAbility(
      name: 'もりのはかせ',
      description: '森ではとくに、めずらしい物を見つけやすい',
      favoriteArea: 'forest',
      rareBonus: 0.05,
    ),
    'koromichi': IslandAbility(
      name: 'ころころ',
      description: '（準備中）',
      favoriteArea: 'river',
    ),
    'mofuashi': IslandAbility(
      name: 'もふもふ',
      description: '（準備中）',
      favoriteArea: 'hill',
    ),
    'yomichiboshi': IslandAbility(
      name: 'よみち',
      description: '（準備中）',
      favoriteArea: 'cape',
    ),
    'chizurin': IslandAbility(
      name: 'ちずづくり',
      description: '（準備中）',
      favoriteArea: 'lighthouse',
    ),
  };

  /// 相性（報告書 34 §3。初期 3 種族の分を先に。あるきのこ × さんぽどりは暫定の追加案）
  static const compat = <(String, String), IslandCompat>{
    ('sanpodori', 'ashipo'): IslandCompat.nakayoshi,
    ('arukinoko', 'sanpodori'): IslandCompat.dekoboko,
  };

  static IslandArea area(String id) => areas.firstWhere((a) => a.id == id);
  static IslandMaterial material(String id) =>
      materials.firstWhere((m) => m.id == id);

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
  });

  /// 島全体の探索ポイント（累計）
  final int points;

  /// 開いたエリア（一度開いたら隠れない）
  final Set<String> unlocked;

  /// 開いたけれど、まだ発見の演出を見ていないエリア（開いた順）
  final List<String> unseen;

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
// 探索（Phase 3 簡易版：計算だけ。素材の受け取りは次の段階。報告書 77 §5）

class IslandExplorer {
  const IslandExplorer({
    required this.id,
    required this.name,
    required this.speciesId,
    required this.stage,
  });
  final String id;
  final String name;
  final String speciesId;
  final GrowthStage stage;

  /// たまごは探索に出ない
  bool get canExplore => stage != GrowthStage.egg;
}

class ExplorationFind {
  const ExplorationFind({
    required this.slot,
    required this.areaId,
    required this.explorerId,
    required this.materialId,
    required this.count,
    this.partnerId,
    this.event,
  });
  final int slot;
  final String areaId;
  final String explorerId;
  final String materialId;
  final int count;

  /// 一緒に行った子（相性のイベントのとき）
  final String? partnerId;

  /// 相性のイベントのひとこと（なければ null）
  final String? event;

  bool get rare => IslandCatalog.material(materialId).rare;
}

class IslandExploration {
  /// その日の探索の結果。何度計算しても同じ（日付と回数から決まる乱数）。
  ///
  /// - 回数は歩数だけで決まり、上限がある（住人が増えても量は増えない）。
  /// - 誰が行くか・何が見つかるかは、住人の得意・好きな場所・相性で少し変わる。
  /// - 健康データ（歩数）は回数を決めるだけ。広告の表示の条件には使わない。
  static List<ExplorationFind> explore({
    required String date,
    required int steps,
    required Set<String> unlocked,
    required List<IslandExplorer> explorers,
    IslandConfig config = IslandConfig.current,
  }) {
    final team = explorers.where((e) => e.canExplore).toList();
    final areas = IslandCatalog.areas
        .where((a) => unlocked.contains(a.id))
        .toList();
    if (team.isEmpty || areas.isEmpty) return const [];
    final out = <ExplorationFind>[];
    for (var slot = 0; slot < config.slotsFor(steps); slot++) {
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
      final atFavorite = ability?.favoriteArea == area.id;
      var rareChance =
          0.05 + (ability?.rareBonus ?? 0) + (atFavorite ? 0.1 : 0);
      var count = 1 + (r.next() < (ability?.extraCountChance ?? 0) ? 1 : 0);

      // 相性：ほかの子が一緒に行くことがある
      String? withId;
      String? event;
      final others = team.where((e) => e.id != who.id).toList();
      if (others.isNotEmpty && r.next() < 0.2) {
        final mate = others[r.nextInt(others.length)];
        switch (IslandCatalog.compatOf(who.speciesId, mate.speciesId)) {
          case IslandCompat.nakayoshi:
            withId = mate.id;
            count += 1;
            event = '${who.name}と${mate.name}は、なかよく探して いつもより多く見つけた！';
          case IslandCompat.dekoboko:
            withId = mate.id;
            rareChance = 1; // ハプニングの先で、めずらしい物が必ず見つかる
            event =
                '${who.name}と${mate.name}はちょっと言い合いに…'
                'でも、まよいこんだ先で めずらしい物を見つけた！';
          case null:
            break;
        }
      }
      final normal = area.materials.where(
        (m) => !IslandCatalog.material(m).rare,
      );
      final rare = area.materials.where((m) => IslandCatalog.material(m).rare);
      final material = r.next() < rareChance && rare.isNotEmpty
          ? rare.first
          : normal.elementAt(r.nextInt(normal.length));
      out.add(
        ExplorationFind(
          slot: slot,
          areaId: area.id,
          explorerId: who.id,
          materialId: material,
          count: count,
          partnerId: withId,
          event: event,
        ),
      );
    }
    return out;
  }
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
