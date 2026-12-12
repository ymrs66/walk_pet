import 'package:flutter/foundation.dart';

import '../island/island.dart';
import 'food_taste.dart';
import 'growth.dart';
import 'personality.dart';
import 'species.dart';

/// キャラクターのプロフィール（Phase 4h）。
///
/// **新しいマスターデータは持たない**。いまある表を集めて並べるだけ：
/// - 名前・段階・紹介文：[SpeciesCatalog]
/// - 性格・ふれあい方のヒント：[Personalities]・[Personality]
/// - だいすき／ちょっとにがてな食材：[FoodTastes]
/// - 得意・好きなエリア・相性：[IslandCatalog]
///
/// 書いていない種族は「まだわからない」になる。あとから元の表に足せば、ここにも出る。
@immutable
class SpeciesProfile {
  const SpeciesProfile({
    required this.species,
    required this.personality,
    required this.loves,
    required this.mehs,
    required this.ability,
    required this.favoriteArea,
    required this.goodWith,
    required this.bumpyWith,
  });

  final SpeciesDef species;
  final Personality personality;

  /// だいすき・ちょっとにがてな食材の ID（`data/models/food.dart` の食材）
  final List<String> loves;
  final List<String> mehs;

  /// 島での得意（決まっていない種族は null）
  final IslandAbility? ability;

  /// 好きなエリアの ID（決まっていない種族は null）
  final String? favoriteArea;

  /// 相性のよい・でこぼこな種族の ID
  final List<String> goodWith;
  final List<String> bumpyWith;

  String get intro => species.description;
  String get hint => species.hint ?? personality.hint;

  /// 得意がまだ決まっていない（名前だけの仮の値）
  bool get abilityPending =>
      ability == null || ability!.description.contains('準備中');

  static SpeciesProfile of(String speciesId) {
    final tastes = FoodTastes.table[speciesId] ?? const {};
    return SpeciesProfile(
      species: SpeciesCatalog.byId(speciesId),
      personality: Personalities.of(speciesId),
      loves: [
        for (final e in tastes.entries)
          if (e.value == FoodTaste.love) e.key,
      ],
      mehs: [
        for (final e in tastes.entries)
          if (e.value == FoodTaste.meh) e.key,
      ],
      ability: IslandCatalog.abilities[speciesId],
      favoriteArea: IslandCatalog.abilities[speciesId]?.favoriteArea,
      goodWith: _partners(speciesId, IslandCompat.nakayoshi),
      bumpyWith: _partners(speciesId, IslandCompat.dekoboko),
    );
  }

  static List<String> _partners(String id, IslandCompat kind) => [
    for (final e in IslandCatalog.compat.entries)
      if (e.value == kind && e.key.$1 == id)
        e.key.$2
      else if (e.value == kind && e.key.$2 == id)
        e.key.$1,
  ];
}

/// 何を見せてよいか（ネタバレ防止）。図鑑の発見の記録と、開いたエリアで決める
@immutable
class ProfileReveal {
  const ProfileReveal({
    required this.discoveries,
    required this.unlockedAreas,
    this.all = false,
  });

  final Set<String> discoveries;
  final Set<String> unlockedAreas;

  /// 開発用：未発見も見せる
  final bool all;

  bool species(String id) =>
      all || discoveries.contains(DiscoveryKey.species(id));
  bool area(String id) => all || unlockedAreas.contains(id);
  bool form(String id, GrowthStage s, String? branch) =>
      all || discoveries.contains(DiscoveryKey.stage(id, s, branch));

  /// 図鑑で見せる絵：見つけた中で、いちばん育ったすがた（なければたまご）
  (GrowthStage, String?) bestForm(SpeciesDef s) {
    var best = (GrowthStage.egg, null as String?);
    final entries = <(GrowthStage, String?)>[
      (GrowthStage.egg, null),
      (GrowthStage.baby, null),
      (GrowthStage.child, null),
      for (final b in s.branches) (GrowthStage.adult, b.id),
      for (final b in s.branches) (GrowthStage.light, b.id),
    ];
    for (final (stage, branch) in entries) {
      if (form(s.id, stage, branch) && stage.index >= best.$1.index) {
        best = (stage, branch);
      }
    }
    return best;
  }
}
