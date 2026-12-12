import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/models/food.dart';
import 'package:walk_pet/domain/pets/food_taste.dart';
import 'package:walk_pet/domain/pets/species.dart';

/// 食材の好み（Phase 4・軽量版）
void main() {
  const initial = ['sanpodori', 'ashipo', 'arukinoko'];
  const foods = ['kinomi', 'ninjin', 'osakana'];

  test('初期 3 種族は、だいすき 1 つ・にがて 1 つ。食材ごとに好きな子とにがてな子が分かれる', () {
    for (final sp in initial) {
      expect(SpeciesCatalog.byId(sp).initial, isTrue);
      final t = [for (final f in foods) FoodTastes.of(sp, f)];
      expect(t.where((x) => x == FoodTaste.love), hasLength(1), reason: sp);
      expect(t.where((x) => x == FoodTaste.meh), hasLength(1), reason: sp);
      expect(FoodTastes.favorite(sp), isNotNull);
    }
    for (final f in foods) {
      final t = [for (final sp in initial) FoodTastes.of(sp, f)];
      expect(t.where((x) => x == FoodTaste.love), hasLength(1), reason: f);
      expect(t.where((x) => x == FoodTaste.meh), hasLength(1), reason: f);
    }
  });

  test('なかよし度は必ず増える（最低 +1）。差は小さい（±1）', () {
    for (final f in allFoods.where((f) => f.kind == FoodKind.normal)) {
      final base = f.expValue;
      expect(FoodTastes.affinityGain(base, FoodTaste.normal), base);
      expect(FoodTastes.affinityGain(base, FoodTaste.love), base + 1);
      final meh = FoodTastes.affinityGain(base, FoodTaste.meh);
      expect(meh, greaterThanOrEqualTo(1));
      expect(base - meh, lessThanOrEqualTo(1));
    }
  });

  test('どの種族も だいすき 1 つ・にがて 1 つ（Phase 4i）。書いていないもの・ふしぎな木の実は「ふつう」', () {
    for (final s in SpeciesCatalog.all) {
      final t = [for (final f in foods) FoodTastes.of(s.id, f)];
      expect(t.where((x) => x == FoodTaste.love), hasLength(1), reason: s.id);
      expect(t.where((x) => x == FoodTaste.meh), hasLength(1), reason: s.id);
    }
    expect(FoodTastes.of('unknown', 'kinomi'), FoodTaste.normal);
    expect(FoodTastes.of('sanpodori', 'mystery_berry'), FoodTaste.normal);
    expect(FoodTastes.reaction(FoodTaste.normal, 'きのみ'), isNull);
  });
}
