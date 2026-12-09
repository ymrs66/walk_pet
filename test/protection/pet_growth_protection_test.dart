// Phase 1a 手順3：現行動作の保護（ペット育成・EXP と成長段階・食材・在庫）
//
// v1.0.3 の仕様として正しい動作だけを固定する。既知の不具合は
// test/known_issues/ に分けている。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/models/food.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/repositories/game_repository.dart';

void main() {
  group('EXP と成長段階（stage1: 0-4 / stage2: 5-11 / stage3: 12+）', () {
    const cases = {
      0: PetStage.stage1,
      4: PetStage.stage1,
      5: PetStage.stage2,
      11: PetStage.stage2,
      12: PetStage.stage3,
      999: PetStage.stage3,
    };
    cases.forEach((exp, stage) {
      test('EXP $exp → $stage', () {
        expect(Pet.stageFromExp(exp), stage);
        expect(Pet.defaultPet.copyWith(exp: exp).stage, stage);
      });
    });

    test('初期ペットは「ぴよすけ」・EXP 0・stage1・通常の姿', () {
      const p = Pet.defaultPet;
      expect(p.id, 'pet_001');
      expect(p.name, 'ぴよすけ');
      expect(p.exp, 0);
      expect(p.stage, PetStage.stage1);
      expect(p.form, PetForm.normal);
      expect(p.formUntilDate, isNull);
    });

    test('段階ごとのラベル・絵文字', () {
      expect(Pet.defaultPet.copyWith(exp: 0).stageLabel, 'たまご');
      expect(Pet.defaultPet.copyWith(exp: 5).stageLabel, 'ひよこ');
      expect(Pet.defaultPet.copyWith(exp: 12).stageLabel, 'げんきどり');
      expect(Pet.defaultPet.copyWith(exp: 12).stageEmoji, '🐓');
    });

    test('名前を変えても EXP・段階・姿は変わらない', () {
      final p = Pet.defaultPet.copyWith(exp: 7, form: PetForm.dwarf);
      final renamed = p.copyWith(name: 'もちこ');
      expect(renamed.name, 'もちこ');
      expect(renamed.exp, 7);
      expect(renamed.stage, PetStage.stage2);
      expect(renamed.form, PetForm.dwarf);
    });
  });

  group('食材マスター', () {
    test('4種類の食材・必要歩数・EXP が v1.0.3 と同じ', () {
      expect(allFoods.map((f) => f.id).toList(),
          ['kinomi', 'ninjin', 'osakana', 'mystery_berry']);
      final byId = {for (final f in allFoods) f.id: f};
      expect(byId['kinomi']!.requiredSteps, 1000);
      expect(byId['kinomi']!.expValue, 1);
      expect(byId['ninjin']!.requiredSteps, 3000);
      expect(byId['ninjin']!.expValue, 3);
      expect(byId['osakana']!.requiredSteps, 5000);
      expect(byId['osakana']!.expValue, 5);
      expect(byId['mystery_berry']!.requiredSteps, 10000);
      expect(byId['mystery_berry']!.expValue, 0);
      expect(byId['mystery_berry']!.kind, FoodKind.transformRandom);
    });

    test('存在しない ID は null', () {
      expect(findFoodById('unknown'), isNull);
    });
  });

  group('ごはんで育つ（GameRepository.feedPet）', () {
    late GameRepository repo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      repo = GameRepository(LocalDatasource(await SharedPreferences.getInstance()));
    });

    test('きのみ5個で stage2、さらに おさかな＋にんじん で stage3（EXP 13）', () async {
      for (var i = 0; i < 5; i++) {
        await repo.addFood('kinomi');
      }
      await repo.addFood('osakana');
      await repo.addFood('ninjin');
      for (var i = 0; i < 5; i++) {
        await repo.feedPet('kinomi');
      }
      expect(repo.loadPet().stage, PetStage.stage2);
      await repo.feedPet('osakana');
      expect(repo.loadPet().exp, 10);
      expect(repo.loadPet().stage, PetStage.stage2);
      await repo.feedPet('ninjin');
      expect(repo.loadPet().exp, 13);
      expect(repo.loadPet().stage, PetStage.stage3);
    });

    test('ごはんの結果は保存され、読み直しても同じ', () async {
      await repo.addFood('ninjin');
      await repo.feedPet('ninjin');
      expect(repo.loadPet().exp, 3);
      expect(repo.loadInventory(), isEmpty);
    });

    test('成長は後退しない（ごはんで EXP が減ることはない）', () async {
      for (final id in ['kinomi', 'ninjin', 'osakana', 'mystery_berry']) {
        await repo.addFood(id);
      }
      var lastExp = 0;
      for (final id in ['kinomi', 'ninjin', 'osakana', 'mystery_berry']) {
        await repo.feedPet(id);
        final exp = repo.loadPet().exp;
        expect(exp, greaterThanOrEqualTo(lastExp));
        lastExp = exp;
      }
    });
  });

  group('在庫（もちもの）', () {
    late GameRepository repo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      repo = GameRepository(LocalDatasource(await SharedPreferences.getInstance()));
    });

    test('同じ食材は個数がまとまり、別の食材は別の行になる', () async {
      await repo.addFood('kinomi');
      await repo.addFood('kinomi');
      await repo.addFood('ninjin');
      final inv = repo.loadInventory();
      expect(inv.length, 2);
      expect(inv.firstWhere((i) => i.foodId == 'kinomi').count, 2);
      expect(inv.firstWhere((i) => i.foodId == 'ninjin').count, 1);
    });

    test('使うと1つ減り、0個になった行は消える', () async {
      await repo.addFood('kinomi');
      await repo.addFood('kinomi');
      final r1 = await repo.consumeFood('kinomi');
      expect(r1.success, isTrue);
      expect(r1.inventory.single.count, 1);
      final r2 = await repo.consumeFood('kinomi');
      expect(r2.success, isTrue);
      expect(r2.inventory, isEmpty);
      final r3 = await repo.consumeFood('kinomi');
      expect(r3.success, isFalse);
    });

    test('存在しない食材ではごはんをあげられず、在庫も EXP も変わらない', () async {
      await repo.addFood('kinomi');
      final r = await repo.feedPet('unknown');
      expect(r.success, isFalse);
      expect(repo.loadInventory().single.count, 1);
      expect(repo.loadPet().exp, 0);
    });
  });
}
