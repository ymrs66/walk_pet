import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/repositories/game_repository.dart';
import 'package:walk_pet/data/models/pet.dart';

/// テスト用の固定 Random（常に指定された値を返す）
class _FixedRandom implements Random {
  final int fixedValue;
  _FixedRandom(this.fixedValue);

  @override
  int nextInt(int max) => fixedValue % max;

  @override
  double nextDouble() => 0.0;

  @override
  bool nextBool() => false;
}

void main() {
  late SharedPreferences prefs;
  late LocalDatasource datasource;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    datasource = LocalDatasource(prefs);
  });

  group('feedPet: mystery_berry 変身', () {
    test('在庫がない場合は失敗', () async {
      final repo = GameRepository(datasource);
      final result = await repo.feedPet('mystery_berry');
      expect(result.success, isFalse);
    });

    test('食べると在庫が1減る', () async {
      final repo = GameRepository(datasource);
      await repo.addFood('mystery_berry');
      await repo.addFood('mystery_berry');

      final inv1 = repo.loadInventory();
      final before =
          inv1.firstWhere((i) => i.foodId == 'mystery_berry').count;
      expect(before, 2);

      final result = await repo.feedPet('mystery_berry');
      expect(result.success, isTrue);

      final after = result.inventory
          .firstWhere((i) => i.foodId == 'mystery_berry')
          .count;
      expect(after, 1);
    });

    test('食べると pet.form != PetForm.normal になる', () async {
      final repo = GameRepository(datasource);
      await repo.addFood('mystery_berry');

      final result = await repo.feedPet('mystery_berry');
      expect(result.success, isTrue);
      expect(result.pet.form, isNot(PetForm.normal));
      expect(result.pet.isTransformed, isTrue);
    });

    test('formUntilDate が null ではない', () async {
      final repo = GameRepository(datasource);
      await repo.addFood('mystery_berry');

      final result = await repo.feedPet('mystery_berry');
      expect(result.success, isTrue);
      expect(result.pet.formUntilDate, isNotNull);

      // ISO8601 文字列としてパースできる
      final parsed = DateTime.parse(result.pet.formUntilDate!);
      expect(parsed.isAfter(DateTime.now()), isTrue);
    });

    test('EXPは増えない', () async {
      final repo = GameRepository(datasource);
      await repo.addFood('mystery_berry');

      final before = repo.loadPet().exp;
      final result = await repo.feedPet('mystery_berry');
      expect(result.success, isTrue);
      expect(result.pet.exp, before);
    });

    test('固定 Random で変身先を制御できる', () async {
      // index 0 → fairy, 1 → werewolf, 2 → dwarf
      final repo = GameRepository(datasource, random: _FixedRandom(0));
      await repo.addFood('mystery_berry');

      final result = await repo.feedPet('mystery_berry');
      expect(result.success, isTrue);
      expect(result.pet.form, PetForm.fairy);
    });

    test('固定 Random index=2 で dwarf になる', () async {
      final repo = GameRepository(datasource, random: _FixedRandom(2));
      await repo.addFood('mystery_berry');

      final result = await repo.feedPet('mystery_berry');
      expect(result.success, isTrue);
      expect(result.pet.form, PetForm.dwarf);
    });
  });

  group('feedPet: 通常食材の挙動が変わらない', () {
    test('kinomi を食べるとEXPが1増える', () async {
      final repo = GameRepository(datasource);
      await repo.addFood('kinomi');

      final result = await repo.feedPet('kinomi');
      expect(result.success, isTrue);
      expect(result.pet.exp, 1);
      expect(result.pet.form, PetForm.normal, reason: '通常食材で変身しないこと');
    });

    test('ninjin を食べるとEXPが3増える', () async {
      final repo = GameRepository(datasource);
      await repo.addFood('ninjin');

      final result = await repo.feedPet('ninjin');
      expect(result.success, isTrue);
      expect(result.pet.exp, 3);
    });

    test('osakana を食べるとEXPが5増える', () async {
      final repo = GameRepository(datasource);
      await repo.addFood('osakana');

      final result = await repo.feedPet('osakana');
      expect(result.success, isTrue);
      expect(result.pet.exp, 5);
    });
  });
}
