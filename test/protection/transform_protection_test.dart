// Phase 1a 手順3：現行動作の保護（変身）
//
// FakeClock で時刻を固定し、3日間の変身期限を境界まで確認する。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/repositories/game_repository.dart';

import '../helpers/fake_clock.dart';

void main() {
  late FakeClock clock;
  late GameRepository repo;
  final start = DateTime(2026, 12, 9, 12, 0);

  setUp(() async {
    clock = FakeClock(start)..install();
    SharedPreferences.setMockInitialValues({});
    repo = GameRepository(
      LocalDatasource(await SharedPreferences.getInstance()),
      random: Random(1),
    );
  });
  tearDown(() => clock.uninstall());

  test('？の木の実で、妖精・狼男・小人のどれかに3日間変身する（EXP は増えない）', () async {
    await repo.addFood('mystery_berry');
    final r = await repo.feedPet('mystery_berry');
    expect(r.success, isTrue);
    expect(r.pet.form,
        isIn([PetForm.fairy, PetForm.werewolf, PetForm.dwarf]));
    expect(r.pet.exp, 0);
    expect(DateTime.parse(r.pet.formUntilDate!), start.add(const Duration(days: 3)));
  });

  test('期限ちょうどまでは変身したまま、期限を過ぎると元の姿に戻る', () async {
    await repo.addFood('mystery_berry');
    await repo.feedPet('mystery_berry');

    clock.setTo(start.add(const Duration(days: 3)));
    expect(await repo.refreshPetFormIfExpired(), isFalse);
    expect(repo.loadPet().isTransformed, isTrue);

    clock.advance(const Duration(minutes: 1));
    expect(await repo.refreshPetFormIfExpired(), isTrue);
    final pet = repo.loadPet();
    expect(pet.form, PetForm.normal);
    expect(pet.formUntilDate, isNull);
  });

  test('元の姿に戻っても EXP と段階はそのまま', () async {
    for (var i = 0; i < 6; i++) {
      await repo.addFood('kinomi');
    }
    for (var i = 0; i < 6; i++) {
      await repo.feedPet('kinomi');
    }
    await repo.addFood('mystery_berry');
    await repo.feedPet('mystery_berry');
    clock.advance(const Duration(days: 4));
    await repo.refreshPetFormIfExpired();
    final pet = repo.loadPet();
    expect(pet.exp, 6);
    expect(pet.stage, PetStage.stage2);
  });

  test('変身中に通常の食材を食べると、EXP が増え、期限がその時点から3日後に延びる', () async {
    await repo.addFood('mystery_berry');
    await repo.feedPet('mystery_berry');

    clock.advance(const Duration(days: 2));
    await repo.addFood('kinomi');
    final r = await repo.feedPet('kinomi');
    expect(r.pet.exp, 1);
    expect(r.pet.isTransformed, isTrue);
    expect(DateTime.parse(r.pet.formUntilDate!),
        clock.now.add(const Duration(days: 3)));
  });

  test('変身していないときは期限チェックで何も変わらない', () async {
    expect(await repo.refreshPetFormIfExpired(), isFalse);
    expect(repo.loadPet().form, PetForm.normal);
  });

  test('残り日数の表示（おおまか）', () {
    final pet = Pet.defaultPet.copyWith(
      form: PetForm.werewolf,
      formUntilDate: start.add(const Duration(days: 3)).toIso8601String(),
    );
    expect(pet.remainingFormDays, 3);
    clock.advance(const Duration(days: 4));
    expect(pet.remainingFormDays, 0);
    expect(Pet.defaultPet.remainingFormDays, isNull);
  });

  test('変身の名前', () {
    expect(Pet.defaultPet.copyWith(form: PetForm.fairy).formLabel, 'かわいい妖精');
    expect(Pet.defaultPet.copyWith(form: PetForm.werewolf).formLabel, '優しい狼男');
    expect(Pet.defaultPet.copyWith(form: PetForm.dwarf).formLabel, 'おしゃべりな小人');
  });
}
