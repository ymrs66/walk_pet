/// 食材の好み（Phase 4・軽量版）。
///
/// - 3 段階：だいすき／ふつう／ちょっとにがて
/// - 効果は、ごはんで上がるなかよし度に小さな差をつけるだけ。
///   **食べられない・なかよし度が下がる・増えない、はない**（最低でも +1）
/// - いまは初期 3 種族だけ。ほかの種族・ふしぎな木の実は、すべて「ふつう」
enum FoodTaste {
  love('だいすき'),
  normal('ふつう'),
  meh('ちょっとにがて');

  const FoodTaste(this.label);
  final String label;
}

class FoodTastes {
  /// だいすき：+1、ちょっとにがて：-1（ただし最低 +1）
  static const loveBonus = 1;
  static const mehPenalty = 1;

  /// 種族 → 食材 → 好み（書いていないものは「ふつう」）。
  /// 1 つの食材が、ある子のだいすき・別の子のにがてになるように分けている
  static const Map<String, Map<String, FoodTaste>> table = {
    // さんぽどり：木の実をついばむのが好き。にんじんは少しかたい
    'sanpodori': {'kinomi': FoodTaste.love, 'ninjin': FoodTaste.meh},
    // あしぽ：おさかなに目がない。小さい木の実はものたりない
    'ashipo': {'osakana': FoodTaste.love, 'kinomi': FoodTaste.meh},
    // あるきのこ：土の野菜（にんじん）が好き。おさかなのにおいは少しにがて
    'arukinoko': {'ninjin': FoodTaste.love, 'osakana': FoodTaste.meh},
  };

  static FoodTaste of(String speciesId, String foodId) =>
      table[speciesId]?[foodId] ?? FoodTaste.normal;

  /// ごはんで上がるなかよし度（[base] は食材ごとの基本の量）
  static int affinityGain(int base, FoodTaste taste) {
    final v = switch (taste) {
      FoodTaste.love => base + loveBonus,
      FoodTaste.normal => base,
      FoodTaste.meh => base - mehPenalty,
    };
    return v < 1 ? 1 : v;
  }

  /// その種族の「だいすき」な食材（なければ null）
  static String? favorite(String speciesId) {
    for (final e in (table[speciesId] ?? const {}).entries) {
      if (e.value == FoodTaste.love) return e.key;
    }
    return null;
  }

  /// 食べたときのひとこと（好みで変える。ふつうは null＝食材ごとの従来の文）
  static String? reaction(FoodTaste taste, String foodName) => switch (taste) {
    FoodTaste.love => 'だいすきな$foodName！ もっとちょうだい！',
    FoodTaste.meh => '$foodNameは ちょっとにがて…でも ぜんぶ食べたよ',
    FoodTaste.normal => null,
  };
}
