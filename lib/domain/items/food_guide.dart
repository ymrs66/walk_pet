import '../../data/models/food.dart';
import '../island/island.dart';
import '../island/material_guide.dart';
import '../pets/food_taste.dart';
import '../pets/growth.dart';
import '../pets/species.dart';
import '../services/ad_policy.dart';
import '../services/rewarded_reward_flow.dart';
import '../services/walk_streak.dart';

/// 食材の「手に入れ方」（Ver.2.1。報告書 171 §2）。ごはんを選ぶ画面から使う共通の部品。
/// あとで もちもの・図鑑からも使えるように、画面から切り離しておく。
///
/// **同じ情報を二重に書かない**：入手先は、いまの決まり・データから組み立てる。
/// - 歩数のおみやげ：[Food.requiredSteps]
/// - 連続ボーナス：[WalkStreak.bonusFood]・[WalkStreak.bonusDays]
/// - 動画：[RewardedRewardFlow.rewardFoods]・[AdPolicyConfig.rewardedDailyLimit]
/// - 島のたべもの：[MaterialGuide.source]
///
/// **ネタバレを防ぐ**：
/// - すきな子は、公開している種族のうち、出会った種族だけ（[SpeciesCatalog.released]）
/// - 島の素材は、見つけたことのある物だけ。開いていない場所の名前は出さない
class FoodGuide {
  /// 歩数のおみやげ（その日の歩数）
  static String steps(Food f) => 'その日に ${_n(f.requiredSteps)}歩 歩くと、1つ もらえる';

  /// ほかの手に入れ方（なければ空）
  static List<String> others(Food f) => [
    if (f.id == WalkStreak.bonusFood)
      '${WalkStreak.bonusDays.join('日・')}日 つづけて歩いた日に もらえる',
    if (RewardedRewardFlow.rewardFoods.contains(f.id))
      '動画を見ると もらえることがある'
          '（${RewardedRewardFlow.rewardFoods.length}つの食材から ひとつ・'
          '1日 ${AdPolicyConfig.rewardedDailyLimit}回まで）',
  ];

  /// きょうの状態（画面に出すだけ。広告などの条件には使わない）。歩数がわからなければ null
  static String? today(Food f, {required bool claimed, required int? steps}) {
    if (claimed) return 'きょう：もらった ✓';
    if (steps == null) return null;
    final left = f.requiredSteps - steps;
    if (left <= 0) return 'きょう：もらえる（アプリを開くと とどきます）';
    return 'きょう：あと ${_n(left)}歩';
  }

  /// まちがえやすい物（名前が似ている・同じ絵）。ふつうの食材どうしと、島のたべもの。
  /// ここに書くのは「どれとどれが紛らわしいか」だけ。名前・入手先は各データから読む
  static const _lookAlike = <String, List<String>>{
    'kinomi': ['island:kinomi_s', 'food:mystery_berry'],
    'mystery_berry': ['food:kinomi'],
  };

  /// 「〇〇とは べつの物」の一文（見つけていない島の素材は書かない）
  static String? notSame(Food f, Set<String> found) {
    final names = [
      for (final k in _lookAlike[f.id] ?? const <String>[])
        ?_lookAlikeName(k, found),
    ];
    if (names.isEmpty) return null;
    return '${names.join('・')}とは べつの物です';
  }

  static String? _lookAlikeName(String key, Set<String> found) {
    final (kind, id) = (key.split(':').first, key.split(':').last);
    if (kind == 'food') {
      final n = findFoodById(id)?.name;
      return n == null ? null : '「$n」';
    }
    final m = IslandCatalog.materialOrNull(id);
    if (m == null || !found.contains(IslandCatalog.discoveryKey(id))) {
      return null;
    }
    return '島の「${m.name}」';
  }

  /// 島のたべもので、まちがえやすい物（見つけた物だけ）。「しまへ」の案内に使う
  static List<IslandMaterial> islandLookAlikes(Food f, Set<String> found) => [
    for (final k in _lookAlike[f.id] ?? const <String>[])
      if (k.startsWith('island:'))
        if (IslandCatalog.materialOrNull(k.substring(7)) case final m?)
          if (found.contains(IslandCatalog.discoveryKey(m.id))) m,
  ];

  /// 島のたべものの手に入れ方（開いていない場所なら、名前を出さない）
  static String islandSource(IslandMaterial m, Set<String> unlockedAreas) {
    final area = MaterialGuide.areaOf(m);
    final open = area.points == 0 || unlockedAreas.contains(area.id);
    if (!open) return '？？？の場所の探索で 見つかる（島の探索が すすむと ひらく）';
    return MaterialGuide.source(m);
  }

  /// この食材が だいすきな子（公開している種族のうち、出会った種族だけ）
  static List<String> lovedBy(Food f, Set<String> found) => [
    for (final s in SpeciesCatalog.released)
      if (found.contains(DiscoveryKey.species(s.id)) &&
          FoodTastes.of(s.id, f.id) == FoodTaste.love)
        s.name,
  ];

  static String _n(int v) => v.toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]},',
  );
}
