import '../../data/models/food.dart';
import 'food_taste.dart';
import 'growth.dart';
import 'satiety.dart';

/// ごはんで少し育つ（Ver.2.1。報告書 171 §3）。
///
/// - 育つ量は、食材ごとの [Food.growthValue] に好みの倍率（満腹度と同じ ×1.2・×0.8）を掛けたもの
/// - 1 匹 1 日 [dailyCap] まで。超える分は 0（ごはんとしては食べる。なかよし度・満腹度は今までどおり）
/// - 育つのは育成エネルギー（`pets.energy`）だけ。**歩数の台帳には書かない**ので、
///   連続記録・歩数のおみやげ・島の探索・合計歩数には入らない
/// - 入らないとき：たまご、島で自由に暮らす子、おなかいっぱい（満腹度 [Satiety.fullFrom] 以上）、
///   断られたとき、？の木の実（値が 0）、島のたべもの（別の経路）
class FoodGrowth {
  /// 1 匹 1 日の上限（報告書 171 §3-3 の B 案。ご確認ずみ）
  static const dailyCap = 500;

  /// 好みの倍率（満腹度と同じ）
  static double rate(FoodTaste taste) => switch (taste) {
    FoodTaste.love => Satiety.loveRate,
    FoodTaste.meh => Satiety.mehRate,
    FoodTaste.normal => 1.0,
  };

  /// 上限を考えない量（好みの倍率つき。四捨五入）
  static int gain(String speciesId, String foodId) {
    final food = findFoodById(foodId);
    if (food == null || food.kind != FoodKind.normal) return 0;
    final base = food.growthValue;
    if (base <= 0) return 0;
    return (base * rate(FoodTastes.of(speciesId, foodId))).round();
  }

  /// きょう、ごはんで入った量。[date] は最後に入れた日。
  /// 端末の日付が戻っている（[today] が [date] より前）ときも 0 に戻さない
  /// （時刻を戻して何度も育てられないように。歩数の守りと同じ考え方）
  static int usedToday(String? date, int count, String today) {
    if (date == null || count <= 0) return 0;
    return today.compareTo(date) <= 0 ? count : 0;
  }

  /// 保存する日付：日付が戻っていたら、前の日付のまま（新しい日が来るまで上限を数え続ける）
  static String saveDate(String? date, String today) =>
      date != null && today.compareTo(date) < 0 ? date : today;

  /// あげたときに実際に入る量と、入らない理由
  static FoodGrowthPreview preview({
    required String speciesId,
    required String foodId,
    required GrowthStage stage,
    required bool isFree,
    required int satiety,
    required int usedToday,
  }) {
    final full = gain(speciesId, foodId);
    if (full <= 0) return const FoodGrowthPreview(0, FoodGrowthBlock.none);
    if (stage == GrowthStage.egg) {
      return const FoodGrowthPreview(0, FoodGrowthBlock.egg);
    }
    if (isFree) return const FoodGrowthPreview(0, FoodGrowthBlock.egg);
    if (Satiety.isFull(satiety)) {
      return const FoodGrowthPreview(0, FoodGrowthBlock.full);
    }
    final left = dailyCap - usedToday;
    if (left <= 0) return const FoodGrowthPreview(0, FoodGrowthBlock.cap);
    final amount = full < left ? full : left;
    return FoodGrowthPreview(
      amount,
      amount < full ? FoodGrowthBlock.partial : FoodGrowthBlock.none,
    );
  }

  /// 画面用：ペットから
  static FoodGrowthPreview forPet(PetGrowth pet, String foodId, DateTime now) =>
      preview(
        speciesId: pet.speciesId,
        foodId: foodId,
        stage: pet.stage,
        isFree: pet.isFree,
        satiety: Satiety.now(pet, now),
        usedToday: pet.foodGrowthToday,
      );

  /// きょう、あといくつ入るか
  static int leftToday(PetGrowth pet) =>
      (dailyCap - pet.foodGrowthToday).clamp(0, dailyCap);

  /// ごはんを選ぶ画面の一言（「そだち +120」など）。何も出さないなら null
  static String? label(FoodGrowthPreview p) => switch (p.block) {
    FoodGrowthBlock.none when p.amount > 0 => 'そだち +${p.amount}',
    FoodGrowthBlock.partial => 'そだち +${p.amount}',
    FoodGrowthBlock.cap => 'そだち きょうは おしまい',
    FoodGrowthBlock.full => 'そだち ―（おなかいっぱい）',
    FoodGrowthBlock.egg => 'そだち ―',
    _ => null,
  };
}

/// 入らない（減る）理由
enum FoodGrowthBlock {
  /// 制限なし（量が 0 なら、もともと育たない食材）
  none,

  /// きょうの残りが少なく、一部だけ入る
  partial,

  /// きょうの上限に届いている
  cap,

  /// おなかいっぱい
  full,

  /// たまご・島で自由に暮らす子
  egg,
}

class FoodGrowthPreview {
  const FoodGrowthPreview(this.amount, this.block);
  final int amount;
  final FoodGrowthBlock block;
}
