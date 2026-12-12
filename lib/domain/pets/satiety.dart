import '../../data/models/food.dart';
import '../island/island.dart';
import '../items/special_items.dart';
import 'food_taste.dart';
import 'growth.dart';

/// 満腹度（Phase 4m）。**数値はここだけ**（暫定。プレイテストで調整する）。
///
/// ■ しくみ
/// - 保存するのは「食べたときの満腹度」と「その時刻」だけ（`pets.satiety`・`pets.satiety_at`）。
///   いまの値は、見るたびに経過時間から計算する（[now]）。減った値は保存しないので、
///   何度開いても・同期しても二重に減らない。バックグラウンドの処理もいらない
/// - 端末の時刻が戻っているあいだは、保存した値のまま（増えも減りもしない）
/// - たまごは おなかがすかない（かえったときから数えはじめる）
/// - 満腹度で変わるのは、機嫌・表情・セリフだけ。なかよし度・育成エネルギー・歩数の報酬・
///   探索は変えない。広告を出す条件にも使わない
class Satiety {
  static const max = 100;
  static const initial = 80;

  /// 1 時間に減る量
  static const decayPerHour = 3.0;

  /// これ以上なら「おなかいっぱい」（ごはんをあげる前に確かめる）
  static const fullFrom = 90;

  /// これ以下なら「おなかぺこぺこ」
  static const hungryAt = 20;

  /// アップデートのとき、最後の食事から計算した値の下限（更新してすぐ空腹にしない）
  static const migrationFloor = 50;

  /// 島の住人は、島でじぶんでも食べるので、これより下がらない
  /// （ごはんをあげられるのはパートナーだけなので、住人を空腹のままにしない）
  static const residentFloor = 50;

  /// 食材ごとの回復量
  static const foods = <String, int>{
    'kinomi': 15,
    'ninjin': 30,
    'osakana': 50,
    // 変身のための木の実。おやつ 1 つ分だけ
    'mystery_berry': 15,
  };
  static const loveRate = 1.2;
  static const mehRate = 0.8;

  /// 島の素材のうち「たべもの」（おくりもの・コレクションは回復しない）
  static const islandFood = 10;

  /// 特殊アイテムのうち、食べるもの（ほかは回復しない）
  static const specialItems = <String, int>{'friendship_berry': 10};

  /// 食材の回復量（好みで増減。四捨五入）
  static int foodGain(String speciesId, String foodId) {
    final base = foods[foodId] ?? 0;
    final rate = switch (FoodTastes.of(speciesId, foodId)) {
      FoodTaste.love => loveRate,
      FoodTaste.meh => mehRate,
      FoodTaste.normal => 1.0,
    };
    return (base * rate).round();
  }

  static int islandGain(MaterialUse use) =>
      use == MaterialUse.food ? islandFood : 0;

  static int specialGain(SpecialItem item) => specialItems[item.id] ?? 0;

  /// [at] に [value] だったときの、いまの満腹度（小数のまま。計算用）
  static double exact(double? value, DateTime? at, DateTime now) {
    final v = (value ?? initial).clamp(0, max).toDouble();
    if (at == null) return v;
    final elapsed = now.difference(at);
    if (elapsed.isNegative) return v; // 時刻が戻っている
    final hours = elapsed.inSeconds / Duration.secondsPerHour;
    return (v - hours * decayPerHour).clamp(0, max).toDouble();
  }

  /// いまの満腹度（0〜100。表示・判定用）。たまごは保存した値のまま
  static int now(PetGrowth pet, DateTime now) => exactNow(pet, now).round();

  static double exactNow(PetGrowth pet, DateTime now) {
    // 島で自由に暮らす子も減らない（Phase 4n）
    if (pet.stage == GrowthStage.egg || pet.isFree) {
      return (pet.satiety ?? initial).toDouble();
    }
    final v = exact(pet.satiety, pet.satietyAt, now);
    return !pet.isPartner && v < residentFloor ? residentFloor.toDouble() : v;
  }

  /// 食べたあとの値
  static double after(double current, int gain) =>
      (current + gain).clamp(0, max).toDouble();

  /// アップデートしたときの値：最後の食事がわかればその時刻に満腹だったとして計算し、
  /// わからなければ初期値
  static double migrated(DateTime? lastFedAt, DateTime now) {
    if (lastFedAt == null || lastFedAt.isAfter(now)) return initial.toDouble();
    final v = exact(max.toDouble(), lastFedAt, now);
    return v < migrationFloor ? migrationFloor.toDouble() : v;
  }

  static bool isFull(int satiety) => satiety >= fullFrom;

  /// 食材の一覧にない ID がまざっていないか（テスト用）
  static bool get coversAllFoods => allFoods.every((f) => foods[f.id] != null);
}
