import 'package:flutter/foundation.dart';

/// 成長段階（Phase 2a）。並び順が成長の順番。
enum GrowthStage { egg, baby, child, adult, light }

/// 成長のしきい値（数値はここだけ。後から変えられる。報告書72 §4）
class GrowthConfig {
  const GrowthConfig({
    this.baby = 3000,
    this.child = 30000,
    this.adult = 120000,
    this.light = 300000,
    this.starEvery = 100000,
    this.touchDailyLimit = 3,
  });

  final int baby;
  final int child;
  final int adult;
  final int light;

  /// ひかりの後、この量ごとに ★ を 1 つ
  final int starEvery;

  /// ふれあい（タップ）でなかよし度が増える 1 日の回数
  final int touchDailyLimit;

  static const GrowthConfig current = GrowthConfig();

  int threshold(GrowthStage s) => switch (s) {
    GrowthStage.egg => 0,
    GrowthStage.baby => baby,
    GrowthStage.child => child,
    GrowthStage.adult => adult,
    GrowthStage.light => light,
  };

  /// エネルギーだけで決まる段階（分岐の選択は考えない）
  GrowthStage byEnergy(int energy) {
    var s = GrowthStage.egg;
    for (final g in GrowthStage.values) {
      if (energy >= threshold(g)) s = g;
    }
    return s;
  }
}

/// なかよし度（ごはん・ふれあい。歩数の成長とは別）
class Affinity {
  static const levels = [0, 5, 15, 30, 60, 100];

  /// ハートの数（0〜5）
  static int hearts(int affinity) {
    var h = 0;
    for (var i = 1; i < levels.length; i++) {
      if (affinity >= levels[i]) h = i;
    }
    return h;
  }

  /// 次のハートまで（最大なら null）
  static int? toNext(int affinity) {
    final h = hearts(affinity);
    return h >= levels.length - 1 ? null : levels[h + 1] - affinity;
  }
}

/// 育成の決まり（純粋な関数）
class GrowthRules {
  /// 新しいたまごを迎えられるか：育成途中（たまご・ベビー・こども）の子が 1 匹もいないこと。
  /// （おとな以上へのパートナーの交代は自由。歩数は 1 匹ずつ育てる）
  static bool canAdoptEgg(Iterable<GrowthStage> stages) =>
      stages.isNotEmpty &&
      stages.every((s) => s.index >= GrowthStage.adult.index);

  /// エネルギーが増えた後の段階。
  /// - 下がらない（[current] より前には戻らない）
  /// - おとなは分岐を選ぶまで待つ（エネルギーは失われない。こどものまま貯まる）
  static GrowthStage advance({
    required GrowthStage current,
    required int energy,
    required String? branch,
    GrowthConfig config = GrowthConfig.current,
  }) {
    var target = config.byEnergy(energy);
    if (target.index >= GrowthStage.adult.index && branch == null) {
      target = GrowthStage.child;
    }
    return target.index > current.index ? target : current;
  }

  /// 旧データの段階（EXP で決まる stage1〜3）から新しい段階へ
  static ({GrowthStage stage, String? branch}) fromLegacyStage(String stage) =>
      switch (stage) {
        'stage1' => (stage: GrowthStage.egg, branch: null),
        'stage2' => (stage: GrowthStage.baby, branch: null),
        _ => (stage: GrowthStage.adult, branch: 'genki'),
      };

  /// 新しい段階を、旧ホームが表示できる段階（stage1〜3）にする（比較用の表示だけ）
  static String toLegacyStage(GrowthStage s) => switch (s) {
    GrowthStage.egg => 'stage1',
    GrowthStage.baby => 'stage2',
    _ => 'stage3',
  };

  static int stars(int energy, {GrowthConfig config = GrowthConfig.current}) =>
      energy < config.light ? 0 : (energy - config.light) ~/ config.starEvery;

  /// 分岐を選べる（エネルギーはおとなに届いたが、まだ選んでいない）
  static bool branchPending(
    GrowthStage stage,
    int energy,
    String? branch, {
    GrowthConfig config = GrowthConfig.current,
  }) => stage == GrowthStage.child && branch == null && energy >= config.adult;
}

/// 図鑑の発見の記録のキー
class DiscoveryKey {
  static String stage(String species, GrowthStage s, String? branch) =>
      '$species/${s.name}/${branch ?? 'base'}';
  static String form(String form) => 'form/$form';
  static String species(String species) => 'species/$species';
}

/// ペット 1 体の育成の状態（SQLite の pets の 1 行）
@immutable
class PetGrowth {
  const PetGrowth({
    required this.id,
    required this.speciesId,
    required this.name,
    required this.stage,
    required this.branch,
    required this.energy,
    required this.affinity,
    required this.stageSeen,
    required this.isPartner,
    required this.form,
    required this.createdAt,
    this.touchesToday = 0,
    this.patStreak = 0,
    this.patAt,
    this.sulkedToday = false,
    this.lastFedAt,
    this.satiety,
    this.satietyAt,
    this.freeSince,
    this.wokeAt,
    this.awakeAt,
    this.fullTries = 0,
    this.fullAt,
    this.bondMax = 0,
  });

  final String id;
  final String speciesId;
  final String name;
  final GrowthStage stage;
  final String? branch;

  /// ペットに反映済みの育成エネルギー
  final int energy;

  /// なかよし度（旧 EXP を引き継ぐ）
  final int affinity;

  /// 進化の演出を見せた段階（[stage] と違えば、演出がまだ）
  final GrowthStage stageSeen;
  final bool isPartner;

  /// 一時変身（normal / fairy / werewolf / dwarf）
  final String form;
  final String createdAt;
  final int touchesToday;

  /// 続けてなでた回数・最後になでた時刻（Phase 4e。時間をあけると機嫌がなおる）
  final int patStreak;
  final String? patAt;

  /// きょう、なですぎでなかよし度が下がった（1 日 1 回まで）
  final bool sulkedToday;

  /// 最後にごはんを食べた時刻
  final DateTime? lastFedAt;

  /// 最後に記録した満腹度と、その時刻（Phase 4m）。いまの値は `Satiety.now` で計算する
  final double? satiety;
  final DateTime? satietyAt;

  /// 島へ送り出した時刻（Phase 4n）。null は育成中（決まりは `PetCare`）
  final DateTime? freeSince;

  /// なでて起こした時刻・起きて相手をした時刻（Phase 4o）。いまの状態は `SleepRules.of`
  final DateTime? wokeAt;
  final DateTime? awakeAt;

  /// 満腹のときにごはんを出された回数と時刻（Phase 4o）。いまの状態は `Appetite`
  final int fullTries;
  final DateTime? fullAt;

  /// なかよし度が最大になったことがあるか（Phase 6-3c。0 まだ・1 演出がまだ・2 演出ずみ）
  final int bondMax;

  /// 「最高の相棒」になった演出が、まだ（ペットごとに 1 回だけ）
  bool get bondMaxPending => bondMax == 1;

  /// 島で自由に暮らしている（育成枠に入らない・パートナーにできない）
  bool get isFree => freeSince != null;

  bool get evolutionPending => stageSeen != stage;
  bool get branchPending => GrowthRules.branchPending(stage, energy, branch);
  int get stars => GrowthRules.stars(energy);
  int get hearts => Affinity.hearts(affinity);
  bool get grownUp => stage.index >= GrowthStage.adult.index;

  /// 次の段階のしきい値（最後の段階なら次の ★）
  int nextThreshold([GrowthConfig c = GrowthConfig.current]) {
    if (stage == GrowthStage.light) return c.light + (stars + 1) * c.starEvery;
    return c.threshold(GrowthStage.values[stage.index + 1]);
  }

  int previousThreshold([GrowthConfig c = GrowthConfig.current]) {
    if (stage == GrowthStage.light) return c.light + stars * c.starEvery;
    return c.threshold(stage);
  }
}
