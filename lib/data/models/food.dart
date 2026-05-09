import 'pet.dart';

/// 食材の種別
enum FoodKind {
  normal,
  transformRandom,
  transformFixed,
}

/// 食材モデル
class Food {
  final String id;
  final String name;
  final int expValue;
  final int requiredSteps;
  final String description; // 世界観サブ文言
  final FoodKind kind;
  final PetForm? targetForm;

  const Food({
    required this.id,
    required this.name,
    required this.expValue,
    required this.requiredSteps,
    this.description = '',
    this.kind = FoodKind.normal,
    this.targetForm,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'expValue': expValue,
        'requiredSteps': requiredSteps,
        'kind': kind.index,
        'targetForm': targetForm?.index,
      };

  factory Food.fromJson(Map<String, dynamic> json) {
    final kindIndex = json['kind'] as int?;
    final kind = (kindIndex != null && kindIndex >= 0 && kindIndex < FoodKind.values.length)
        ? FoodKind.values[kindIndex]
        : FoodKind.normal;

    final targetFormIndex = json['targetForm'] as int?;
    final targetForm = (targetFormIndex != null && targetFormIndex >= 0 && targetFormIndex < PetForm.values.length)
        ? PetForm.values[targetFormIndex]
        : null;

    return Food(
      id: json['id'] as String,
      name: json['name'] as String,
      expValue: json['expValue'] as int,
      requiredSteps: json['requiredSteps'] as int,
      kind: kind,
      targetForm: targetForm,
    );
  }
}

/// マスターデータ: 全食材一覧
const List<Food> allFoods = [
  Food(
    id: 'kinomi',
    name: 'きのみ',
    expValue: 1,
    requiredSteps: 1000,
    description: 'ちいさな森のめぐみ',
  ),
  Food(
    id: 'ninjin',
    name: 'にんじん',
    expValue: 3,
    requiredSteps: 3000,
    description: 'あまくて元気が出る',
  ),
  Food(
    id: 'osakana',
    name: 'おさかな',
    expValue: 5,
    requiredSteps: 5000,
    description: 'ちょっと特別なごちそう',
  ),
  Food(
    id: 'mystery_berry',
    name: '？の木の実',
    expValue: 0,
    requiredSteps: 10000,
    description: '食べると不思議な姿に変わるかも',
    kind: FoodKind.transformRandom,
  ),
];

/// IDから食材を検索
Food? findFoodById(String id) {
  try {
    return allFoods.firstWhere((f) => f.id == id);
  } catch (_) {
    return null;
  }
}
