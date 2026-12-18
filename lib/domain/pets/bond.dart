import 'growth.dart';

/// なかよし度の段階（Phase 6-3c・暫定。段階・名前・ボーナスはここだけで決める）。
///
/// 段階の境目は、今までのハート（[Affinity.levels]）をそのまま使う：
/// ハート 3（30）・4（60）・5（100）。なでたときの反応を決める `Closeness` とは別。
/// いまのなかよし度で決まる（下がれば段階も下がり、上がれば戻る）。
///
/// **なかよし度の数には上限がない。** 100 で「最高の相棒」＝いちばん上の段階になり、
/// そのあとも数は増えつづける（思い出として残す。前からの数も減らさない）。
/// ハート・探索のボーナスは 100 のときと同じ（×1.5）で、それ以上は増えない。
/// なかよし度が下がる遊びはない（`GrowthOps.addAffinity` の呼び出しは、どれも足すだけ）
enum BondLevel {
  normal(0, null, 1.0),
  friend(3, '仲良し', 1.2),
  bestFriend(4, '大の仲良し', 1.3),
  partner(5, '最高の相棒', 1.5);

  const BondLevel(this.hearts, this.label, this.findTimes);

  /// この段階になるハートの数
  final int hearts;

  /// 関係の名前（ふつうは null）
  final String? label;

  /// 島の探索で素材を見つける確率の倍率（探索に行った子のものだけを使う）
  final double findTimes;

  /// この段階になるなかよし度
  int get affinity => Affinity.levels[hearts];

  static BondLevel of(int affinity) {
    final h = Affinity.hearts(affinity);
    return values.lastWhere((b) => h >= b.hearts);
  }

  bool get isMax => this == values.last;

  /// 次の段階（最大なら null）
  BondLevel? get next => isMax ? null : values[index + 1];

  /// 最大になるなかよし度
  static int get maxAffinity => values.last.affinity;

  /// 「×1.2」
  static String times(double t) => '×${t.toStringAsFixed(1)}';
}

/// なかよし度が初めて最大になったときの演出のことば
class BondLines {
  static const _bySpecies = <String, String>{
    'sanpodori': 'きみと いっしょに お散歩するのが、いちばん大好き！',
    'ashipo': 'ずっと ずっと、きみの となりを 歩きたいな！',
    'arukinoko': '……きみの そばが、森より 落ちつくの〜',
  };
  static String max(String speciesId) =>
      _bySpecies[speciesId] ?? 'きみと いっしょに 歩けて、しあわせ！';
}
