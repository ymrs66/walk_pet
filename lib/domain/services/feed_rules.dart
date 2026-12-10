import 'dart:math';

import '../../data/models/food.dart';
import '../../data/models/pet.dart';

/// ごはんを食べたときのペットの変化（育成のルール）。
///
/// 旧データ（SharedPreferences）でも SQLite でも同じ規則を使うため、ここにまとめる
/// （Phase 1b で GameRepository から取り出した。規則そのものは変えていない）。
class FeedRules {
  /// ランダム変身の候補
  static const transformableForms = [
    PetForm.fairy,
    PetForm.werewolf,
    PetForm.dwarf,
  ];

  /// 変身の期間・変身中にふつうの食材を食べたときの延長
  static const formDuration = Duration(days: 3);

  /// [food] を食べた後のペット。食べられない食材（確定変身で変身先がない）なら null。
  static Pet? apply(Pet pet, Food food, DateTime now, Random random) {
    final until = now.add(formDuration).toIso8601String();
    switch (food.kind) {
      case FoodKind.normal:
        // EXP を足す（段階は EXP から決まる）。変身中なら期限を今から 3 日後に延ばす
        final updated = pet.copyWith(exp: pet.exp + food.expValue);
        return updated.isTransformed
            ? updated.copyWith(formUntilDate: until)
            : updated;
      case FoodKind.transformRandom:
        // EXP は足さない
        final form =
            transformableForms[random.nextInt(transformableForms.length)];
        return pet.copyWith(form: form, formUntilDate: until);
      case FoodKind.transformFixed:
        if (food.targetForm == null) return null;
        return pet.copyWith(form: food.targetForm, formUntilDate: until);
    }
  }
}
