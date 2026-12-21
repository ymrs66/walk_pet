// Ver.2.1：食材の「手に入れ方」（報告書 171 §2、ご確認ずみ）。
// - 入手先は、いまの決まり・データから組み立てる（同じ情報を二重に書かない）
// - きのみ・島の「ちいさなきのみ」・？の木の実を区別する
// - 未公開の種族・出会っていない種族・見つけていない素材・開いていない場所は出さない
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/models/food.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/items/food_guide.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/domain/services/ad_policy.dart';
import 'package:walk_pet/domain/services/rewarded_reward_flow.dart';
import 'package:walk_pet/domain/services/walk_streak.dart';

void main() {
  final kinomi = findFoodById('kinomi')!;
  final ninjin = findFoodById('ninjin')!;
  final berry = findFoodById('mystery_berry')!;

  test('歩数のおみやげ：食材ごとの歩数から作る', () {
    for (final f in allFoods) {
      expect(FoodGuide.steps(f), contains('歩 歩くと、1つ もらえる'));
    }
    expect(FoodGuide.steps(kinomi), 'その日に 1,000歩 歩くと、1つ もらえる');
    expect(FoodGuide.steps(berry), 'その日に 10,000歩 歩くと、1つ もらえる');
  });

  test('ほかの手に入れ方：連続ボーナス（きのみだけ）と動画（ふつうの 3 つだけ）', () {
    expect(WalkStreak.bonusFood, 'kinomi');
    expect(WalkStreak.bonusDays, [3, 7]);
    final k = FoodGuide.others(kinomi);
    expect(k.first, '3日・7日 つづけて歩いた日に もらえる');
    expect(k.last, contains('1日 ${AdPolicyConfig.rewardedDailyLimit}回まで'));
    expect(FoodGuide.others(ninjin).single, contains('動画'));
    expect(RewardedRewardFlow.rewardFoods, isNot(contains('mystery_berry')));
    expect(FoodGuide.others(berry), isEmpty);
  });

  test('きょうの状態：もらった／もらえる／あと何歩。歩数がわからなければ出さない', () {
    expect(FoodGuide.today(ninjin, claimed: true, steps: 10), 'きょう：もらった ✓');
    expect(FoodGuide.today(ninjin, claimed: false, steps: 2680), 'きょう：あと 320歩');
    expect(
      FoodGuide.today(ninjin, claimed: false, steps: 3000),
      'きょう：もらえる（アプリを開くと とどきます）',
    );
    expect(FoodGuide.today(ninjin, claimed: false, steps: null), isNull);
  });

  test('きのみ・ちいさなきのみ・？の木の実を区別する。見つけていない素材は書かない', () {
    expect(FoodGuide.notSame(kinomi, {}), '「？の木の実」とは べつの物です');
    final found = {IslandCatalog.discoveryKey('kinomi_s')};
    expect(FoodGuide.notSame(kinomi, found), '島の「ちいさなきのみ」・「？の木の実」とは べつの物です');
    expect(FoodGuide.notSame(berry, {}), '「きのみ」とは べつの物です');
    expect(FoodGuide.notSame(ninjin, found), isNull);
    expect(FoodGuide.islandLookAlikes(kinomi, {}), isEmpty);
    expect(FoodGuide.islandLookAlikes(kinomi, found).single.id, 'kinomi_s');
  });

  test('島のたべもの：開いていない場所の名前は出さない', () {
    final closed = IslandCatalog.areas.firstWhere((a) => a.points > 0);
    final m = IslandCatalog.materialOrNull(
      closed.materials.firstWhere(
        (id) => IslandCatalog.materialOrNull(id) != null,
      ),
    )!;
    expect(FoodGuide.islandSource(m, {}), isNot(contains(closed.name)));
    expect(FoodGuide.islandSource(m, {}), contains('？？？'));
    expect(FoodGuide.islandSource(m, {closed.id}), contains(closed.name));
    final first = IslandCatalog.materialOrNull('kinomi_s')!;
    expect(FoodGuide.islandSource(first, {}), contains('「'));
  });

  test('だいすきな子：公開していて、出会った種族だけ（未公開の種族は出さない）', () {
    expect(FoodGuide.lovedBy(kinomi, {}), isEmpty);
    final all = {
      for (final s in SpeciesCatalog.all) DiscoveryKey.species(s.id),
    };
    final released = {for (final s in SpeciesCatalog.released) s.name};
    for (final f in allFoods) {
      for (final name in FoodGuide.lovedBy(f, all)) {
        expect(released, contains(name), reason: '${f.id}：$name');
      }
    }
    expect(FoodGuide.lovedBy(kinomi, all), ['さんぽどり']);
  });
}
