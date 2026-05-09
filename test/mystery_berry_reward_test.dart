import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/repositories/game_repository.dart';
import 'package:walk_pet/data/models/food.dart';

void main() {
  late SharedPreferences prefs;
  late LocalDatasource datasource;
  late GameRepository repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    datasource = LocalDatasource(prefs);
    repo = GameRepository(datasource);
  });

  group('mystery_berry 報酬', () {
    test('9999歩では mystery_berry が受け取れない', () async {
      final result = await repo.claimReward('mystery_berry', 9999);
      expect(result.success, isFalse);
      expect(result.rewardState.hasClaimed('mystery_berry'), isFalse);
    });

    test('10000歩では mystery_berry が受け取れる', () async {
      final result = await repo.claimReward('mystery_berry', 10000);
      expect(result.success, isTrue);
      expect(result.rewardState.hasClaimed('mystery_berry'), isTrue);
    });

    test('受け取ると inventory に mystery_berry が1個追加される', () async {
      final result = await repo.claimReward('mystery_berry', 10000);
      expect(result.success, isTrue);
      final mysteryBerry =
          result.inventory.firstWhere((i) => i.foodId == 'mystery_berry');
      expect(mysteryBerry.count, 1);
    });

    test('同じ日に二重受取できない', () async {
      await repo.claimReward('mystery_berry', 10000);
      final result2 = await repo.claimReward('mystery_berry', 10000);
      expect(result2.success, isFalse);
      // 在庫は1つのまま
      final mysteryBerry =
          result2.inventory.firstWhere((i) => i.foodId == 'mystery_berry');
      expect(mysteryBerry.count, 1);
    });
  });

  group('既存食材の報酬挙動が変わらない', () {
    test('kinomi: 1000歩で受取可能', () async {
      final result = await repo.claimReward('kinomi', 1000);
      expect(result.success, isTrue);
      expect(result.rewardState.hasClaimed('kinomi'), isTrue);
    });

    test('ninjin: 3000歩で受取可能', () async {
      final result = await repo.claimReward('ninjin', 3000);
      expect(result.success, isTrue);
      expect(result.rewardState.hasClaimed('ninjin'), isTrue);
    });

    test('osakana: 5000歩で受取可能', () async {
      final result = await repo.claimReward('osakana', 5000);
      expect(result.success, isTrue);
      expect(result.rewardState.hasClaimed('osakana'), isTrue);
    });

    test('既存食材の kind は FoodKind.normal', () {
      final kinomi = findFoodById('kinomi')!;
      final ninjin = findFoodById('ninjin')!;
      final osakana = findFoodById('osakana')!;
      expect(kinomi.kind, FoodKind.normal);
      expect(ninjin.kind, FoodKind.normal);
      expect(osakana.kind, FoodKind.normal);
    });

    test('mystery_berry の kind は FoodKind.transformRandom', () {
      final mysteryBerry = findFoodById('mystery_berry')!;
      expect(mysteryBerry.kind, FoodKind.transformRandom);
      expect(mysteryBerry.expValue, 0);
      expect(mysteryBerry.requiredSteps, 10000);
    });
  });
}
