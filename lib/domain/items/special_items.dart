import 'package:flutter/foundation.dart';

/// 特殊アイテム（Phase 4d）。名前・効果・数値は暫定。ここだけ直せば変えられる。
///
/// ■ 歩数とブーストの取り扱い（報告書 86 §3）
/// - 実際の歩数・健康データ・歩数グラフ・連続記録・歩数のおみやげ・探索の回数は変えない。
/// - 効くのはゲームの中の「育成エネルギー」「島の探索ポイント」「探索の結果（これから作る回）」だけ。
/// - 使う前に**届いていた**歩数には効かない：使う直前に同期し、その時点までの記録は効果なしで反映してから始める。
///   同じ日の「使う前に歩いたが、あとから届いた分」には効くことがある（説明文もそう書く。報告書 98）。
///   歩数を確認できなかったとき（取得の失敗・未許可）は、安全側として「あしたの歩数から」始める。
/// - 追加した分は別の記録（`boost_grants`）に残す（実際に歩いた分・移行の補填・開発用と混ぜない）。
enum SpecialEffect {
  /// 次の N 歩分、育成エネルギーを ×rate%（使ったペットに付く）
  energyBoost,

  /// 次の N 歩分、島の探索ポイントを ×rate%（島に付く）
  islandBoost,

  /// 次に素材が見つかる N 回で、めずらしい物の確率 + rate ポイント（見つからない回では減らない）
  rareBoost,

  /// 次に素材が見つかる N 回で、素材を + rate こ（見つからない回では減らない）
  extraMaterial,

  /// すぐに：パートナーのなかよし度 + rate
  affinity,

  /// すぐに：今のゆめのすがたを rate 日のばす
  dreamExtend;

  /// 歩数で減る（残り歩数を表示する）
  bool get bySteps => this == energyBoost || this == islandBoost;

  /// 探索の回数で減る
  bool get byFinds => this == rareBoost || this == extraMaterial;

  /// 使ったらその場で終わる（使用中の表示はない）
  bool get instant => this == affinity || this == dreamExtend;
}

@immutable
class SpecialItem {
  const SpecialItem({
    required this.id,
    required this.name,
    required this.emoji,
    required this.effect,
    required this.amount,
    required this.rate,
    required this.description,
  });

  final String id;
  final String name;

  /// 仮の見た目（画像ができるまで）
  final String emoji;
  final SpecialEffect effect;

  /// 歩数・回数（すぐに効く物は 0）
  final int amount;

  /// 倍率（%）・ポイント・こ数・日数（[effect] による）
  final int rate;
  final String description;
}

class SpecialItems {
  /// 図鑑の発見の記録（`discoveries`）のキー
  static const discoveryPrefix = 'special:';
  static String discoveryKey(String id) => '$discoveryPrefix$id';

  static const all = <SpecialItem>[
    SpecialItem(
      id: 'boost_shoes',
      name: 'てくてくシューズ',
      emoji: '👟',
      effect: SpecialEffect.energyBoost,
      amount: 3000,
      rate: 200,
      description: '使ったあとに とどいた歩数 3,000歩ぶん、育成エネルギーが 2ばいになる（使った子だけ）',
    ),
    SpecialItem(
      id: 'magic_compass',
      name: 'ふしぎなコンパス',
      emoji: '🧭',
      effect: SpecialEffect.islandBoost,
      amount: 3000,
      rate: 150,
      description: '使ったあとに とどいた歩数 3,000歩ぶん、島の探索ポイントが 1.5ばいになる',
    ),
    SpecialItem(
      id: 'lucky_clover',
      name: 'しあわせのクローバー',
      emoji: '🍀',
      effect: SpecialEffect.rareBoost,
      amount: 3,
      rate: 10,
      description: 'これから素材を見つける 3回、めずらしい物が見つかりやすくなる（何も見つからなかった探索では へらない）',
    ),
    SpecialItem(
      id: 'friendship_berry',
      name: 'なかよしの実',
      emoji: '🍒',
      effect: SpecialEffect.affinity,
      amount: 0,
      rate: 10,
      description: 'おさんぽ相棒と食べると、なかよし度が 10 上がる',
    ),
    SpecialItem(
      id: 'souvenir_bag',
      name: 'おみやげバッグ',
      emoji: '👜',
      effect: SpecialEffect.extraMaterial,
      amount: 1,
      rate: 1,
      description: 'つぎに素材を見つけたとき、1つ多く持ち帰る（見つかるまで なくならない）',
    ),
    SpecialItem(
      id: 'dream_bell',
      name: 'ゆめの鈴',
      emoji: '🔔',
      effect: SpecialEffect.dreamExtend,
      amount: 0,
      rate: 1,
      description: 'いまの ゆめのすがた を 1日 のばす（ゆめのすがたのときだけ使える）',
    ),
  ];

  static SpecialItem? byId(String id) {
    for (final i in all) {
      if (i.id == id) return i;
    }
    return null;
  }

  static SpecialItem? byEffect(SpecialEffect e) {
    for (final i in all) {
      if (i.effect == e) return i;
    }
    return null;
  }

  /// 歩数ブーストの追加分。これまでに [used] 歩ぶん効いていて、新しく [steps] 歩ぶん効かせる。
  /// 端数は累計で計算する（少しずつ届いても、まとめて届いても同じ合計になる）
  static int extraFor(int used, int steps, int ratePercent) {
    final r = ratePercent - 100;
    if (r <= 0 || steps <= 0) return 0;
    return ((used + steps) * r) ~/ 100 - (used * r) ~/ 100;
  }
}

/// 使用中（または終わったばかり）の効果
@immutable
class ActiveBoost {
  const ActiveBoost({
    required this.id,
    required this.itemId,
    required this.effect,
    required this.total,
    required this.used,
    required this.rate,
    required this.startDate,
    this.petId,
    this.ended = false,
  });

  final int id;
  final String itemId;
  final SpecialEffect effect;
  final int total;
  final int used;
  final int rate;
  final String startDate;

  /// 育成エネルギーのブーストを使ったペット（ほかは null＝島に付く）
  final String? petId;
  final bool ended;

  int get remaining => total - used;
  SpecialItem? get item => SpecialItems.byId(itemId);
}

/// アイテムを使った結果
enum ItemUseStatus {
  /// 使った（効果が始まった・すぐに効いた）
  used,

  /// 持っていない
  none,

  /// 同じ種類の効果が使用中
  alreadyActive,

  /// いまは使えない（たまご・ゆめのすがたではない など）
  notApplicable,
}

@immutable
class ItemUseResult {
  const ItemUseResult(
    this.status, {
    this.startsTomorrow = false,
    this.gained = 0,
  });
  final ItemUseStatus status;

  /// 歩数を確認できなかったので、あしたの歩数から効く
  final bool startsTomorrow;

  /// すぐに効いた量（なかよし度など）
  final int gained;
}
