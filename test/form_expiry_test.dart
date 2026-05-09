import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/repositories/game_repository.dart';
import 'package:walk_pet/data/models/pet.dart';

/// テスト用の固定 Random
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

  group('refreshPetFormIfExpired', () {
    test('通常姿のペットは何もしない', () async {
      final repo = GameRepository(datasource);
      final result = await repo.refreshPetFormIfExpired();
      expect(result, isFalse);
      expect(repo.loadPet().form, PetForm.normal);
    });

    test('変身中で期限内なら何もしない', () async {
      final repo = GameRepository(datasource, random: _FixedRandom(0));
      await repo.addFood('mystery_berry');
      await repo.feedPet('mystery_berry');

      // 変身直後は期限内
      final result = await repo.refreshPetFormIfExpired();
      expect(result, isFalse);
      expect(repo.loadPet().form, isNot(PetForm.normal));
    });

    test('変身中で期限切れなら通常姿に戻す', () async {
      final repo = GameRepository(datasource, random: _FixedRandom(0));

      // 手動で期限切れの変身状態を作る
      final pet = repo.loadPet();
      final expiredDate =
          DateTime.now().subtract(const Duration(hours: 1)).toIso8601String();
      final transformedPet = pet.copyWith(
        form: PetForm.fairy,
        formUntilDate: expiredDate,
      );
      await repo.savePet(transformedPet);

      expect(repo.loadPet().form, PetForm.fairy);

      final result = await repo.refreshPetFormIfExpired();
      expect(result, isTrue);
      expect(repo.loadPet().form, PetForm.normal);
      expect(repo.loadPet().formUntilDate, isNull);
    });

    test('formUntilDate が null の変身ペットは通常姿に戻す', () async {
      final repo = GameRepository(datasource);

      // formUntilDate が null だが変身中の不正状態
      final pet = repo.loadPet();
      final badPet = Pet(
        id: pet.id,
        name: pet.name,
        exp: pet.exp,
        stage: pet.stage,
        form: PetForm.werewolf,
        formUntilDate: null,
      );
      await repo.savePet(badPet);

      final result = await repo.refreshPetFormIfExpired();
      expect(result, isTrue);
      expect(repo.loadPet().form, PetForm.normal);
    });
  });

  group('変身中の餌やりで期限延長', () {
    test('変身中に通常食材を食べると期限がリフレッシュされる', () async {
      final repo = GameRepository(datasource, random: _FixedRandom(0));

      // 変身させる
      await repo.addFood('mystery_berry');
      await repo.feedPet('mystery_berry');
      final afterTransform = repo.loadPet();
      expect(afterTransform.isTransformed, isTrue);

      final originalUntil = afterTransform.formUntilDate!;

      // 少し待って (同じテスト内なのでほぼ同時だが)
      // 通常食材を食べさせる
      await repo.addFood('kinomi');
      final result = await repo.feedPet('kinomi');
      expect(result.success, isTrue);

      // EXPは増えている
      expect(result.pet.exp, 1);

      // 変身は維持されている
      expect(result.pet.isTransformed, isTrue);
      expect(result.pet.form, PetForm.fairy);

      // formUntilDate は更新されている（新しい値）
      expect(result.pet.formUntilDate, isNotNull);
      // 少なくとも元の値以上（更新されている）
      final updatedUntil = DateTime.parse(result.pet.formUntilDate!);
      final original = DateTime.parse(originalUntil);
      expect(
        updatedUntil.isAfter(original) ||
            updatedUntil.isAtSameMomentAs(original),
        isTrue,
      );
    });

    test('通常状態で通常食材を食べてもformUntilDateは変わらない', () async {
      final repo = GameRepository(datasource);
      await repo.addFood('kinomi');
      final result = await repo.feedPet('kinomi');
      expect(result.success, isTrue);
      expect(result.pet.form, PetForm.normal);
      expect(result.pet.formUntilDate, isNull);
    });
  });

  group('Pet model: clearForm / remainingFormDays / isFormExpired', () {
    test('clearForm で通常姿に戻る', () {
      const pet = Pet(
        id: 'test',
        name: 'テスト',
        exp: 5,
        stage: PetStage.stage2,
        form: PetForm.fairy,
        formUntilDate: '2099-01-01T00:00:00.000',
      );

      final cleared = pet.clearForm();
      expect(cleared.form, PetForm.normal);
      expect(cleared.formUntilDate, isNull);
      expect(cleared.exp, 5, reason: 'EXPは維持されること');
      expect(cleared.stage, PetStage.stage2, reason: 'stageは維持されること');
    });

    test('remainingFormDays: 未変身なら null', () {
      const pet = Pet(id: 'test', name: 'テスト');
      expect(pet.remainingFormDays, isNull);
    });

    test('remainingFormDays: 期限内なら正の値', () {
      final future =
          DateTime.now().add(const Duration(days: 2, hours: 12)).toIso8601String();
      final pet = Pet(
        id: 'test',
        name: 'テスト',
        form: PetForm.fairy,
        formUntilDate: future,
      );
      expect(pet.remainingFormDays, greaterThanOrEqualTo(2));
    });

    test('remainingFormDays: 期限切れなら 0', () {
      final past =
          DateTime.now().subtract(const Duration(hours: 1)).toIso8601String();
      final pet = Pet(
        id: 'test',
        name: 'テスト',
        form: PetForm.fairy,
        formUntilDate: past,
      );
      expect(pet.remainingFormDays, 0);
    });

    test('isFormExpired: 通常姿は false', () {
      const pet = Pet(id: 'test', name: 'テスト');
      expect(pet.isFormExpired, isFalse);
    });

    test('isFormExpired: 期限内は false', () {
      final future =
          DateTime.now().add(const Duration(days: 3)).toIso8601String();
      final pet = Pet(
        id: 'test',
        name: 'テスト',
        form: PetForm.fairy,
        formUntilDate: future,
      );
      expect(pet.isFormExpired, isFalse);
    });

    test('isFormExpired: 期限切れは true', () {
      final past =
          DateTime.now().subtract(const Duration(hours: 1)).toIso8601String();
      final pet = Pet(
        id: 'test',
        name: 'テスト',
        form: PetForm.fairy,
        formUntilDate: past,
      );
      expect(pet.isFormExpired, isTrue);
    });

    test('isFormExpired: formUntilDate が null なら true', () {
      const pet = Pet(
        id: 'test',
        name: 'テスト',
        form: PetForm.werewolf,
      );
      expect(pet.isFormExpired, isTrue);
    });
  });
}
