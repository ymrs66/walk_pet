// Ver.2.1 Step 2：操作する子を ID で決める（報告書 165 §3・§6、報告書 167）。
//
// - ごはん・ふしぎな木の実・名前・島のたべものは、指定した子だけに効く
// - いない子・島で自由に暮らす子を指定したら、何も減らさず・何も変えずに終える（ほかの子で代わりにしない）
// - 途中でパートナーが替わっても、最初に決めた子のまま
// - 連打しても二重に減らない
// - 歩数はパートナーにだけ入る
// - 変身の期限は、パートナー以外（育てている子・島の子）も見る。二重に戻さない
// - 「ホームで見ている子」は、まだいつもパートナー
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/models/food.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/pets/appetite.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/feed_flow.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  late FakeClock clock;
  late FakeHealthRepository health;
  late SharedPreferences prefs;
  late StorageLocations loc;
  late ProviderContainer c;

  DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
  GameSnapshot snap() => store().snapshot;
  PetGrowth pet(String id) => snap().pets.firstWhere((p) => p.id == id);
  int foods(String id) =>
      snap().inventory.where((i) => i.foodId == id).firstOrNull?.count ?? 0;
  GameActions a() => c.read(gameActionsProvider);

  /// パートナー（おとな）と、育てている子 1 匹・島で自由に暮らす子 1 匹
  late String partner, raising, free;

  Future<void> start() async {
    prefs = await preparePrefs({});
    loc = await tempLocations();
    c = await createDbContainer(prefs: prefs, health: health, locations: loc);
    c.listen(stepProvider, (_, _) {});
    await store().debugSetGrowth(GrowthStage.adult, 'genki');
    await store().debugAddResident('ashipo');
    await store().debugAddResident('arukinoko');
    partner = snap().pets.firstWhere((p) => p.isPartner).id;
    raising = snap().pets.firstWhere((p) => p.speciesId == 'ashipo').id;
    free = snap().pets.firstWhere((p) => p.speciesId == 'arukinoko').id;
    final db = store().db.rawDatabase;
    await db.update(
      'pets',
      {'free_since': '2026-12-01T00:00:00.000'},
      where: 'id = ?',
      whereArgs: [free],
    );
    // おなかをすかせておく（断らない）
    for (final id in [partner, raising, free]) {
      await store().debugSetSatiety(0, petId: id);
    }
  }

  setUp(() {
    clock = FakeClock(DateTime(2026, 12, 21, 10))..install();
    addTearDown(clock.uninstall);
    health = FakeHealthRepository(steps: 0);
  });


  group('ごはん', () {
    test('指定した子だけに効く。食材は 1 つだけ減る。パートナーは変わらない', () async {
      await start();
      await store().debugAddFood('ninjin');
      final p0 = pet(partner), r0 = pet(raising);
      final r = await a().offerFood('ninjin', petId: raising);
      expect(r.ok, isTrue);
      expect(foods('ninjin'), 0);
      expect(pet(raising).affinity, greaterThan(r0.affinity));
      expect(pet(raising).satiety, greaterThan(r0.satiety ?? 0));
      expect(pet(partner).affinity, p0.affinity);
      expect(pet(partner).satiety, p0.satiety);
      expect(pet(partner).energy, p0.energy);
    });

    test('ID なしは、いままでどおりパートナー', () async {
      await start();
      await store().debugAddFood('ninjin');
      final p0 = pet(partner), r0 = pet(raising);
      expect((await a().offerFood('ninjin')).ok, isTrue);
      expect(pet(partner).affinity, greaterThan(p0.affinity));
      expect(pet(raising).affinity, r0.affinity);
    });

    test('いない子・島で自由に暮らす子：食材を減らさず、だれも変えない', () async {
      await start();
      await store().debugAddFood('ninjin');
      final before = {for (final p in snap().pets) p.id: p.affinity};
      for (final id in ['no_such_pet', free]) {
        final r = await a().offerFood('ninjin', petId: id);
        expect(r.status, FeedStatus.unavailable, reason: id);
      }
      expect(foods('ninjin'), 1);
      expect({for (final p in snap().pets) p.id: p.affinity}, before);
    });

    test('ふしぎな木の実：指定した子だけが変身する', () async {
      await start();
      await store().debugAddFood('mystery_berry');
      expect((await a().offerFood('mystery_berry', petId: raising)).ok, isTrue);
      expect(pet(raising).form, isNot('normal'));
      expect(pet(partner).form, 'normal');
      expect(snap().pet.isTransformed, isFalse, reason: 'パートナーの姿はそのまま');
      expect(foods('mystery_berry'), 0);
    });

    test('連打：食材 1 つに同時に 2 回あげても、1 回だけ', () async {
      await start();
      await store().debugAddFood('ninjin');
      final rs = await Future.wait([
        a().offerFood('ninjin', petId: raising),
        a().offerFood('ninjin', petId: raising),
      ]);
      expect(rs.where((r) => r.ok), hasLength(1));
      expect(foods('ninjin'), 0);
    });

    test('途中でパートナーを替えても、最初に決めた子にあげる', () async {
      await start();
      await store().debugAddFood('ninjin');
      final p0 = pet(partner), r0 = pet(raising);
      final feeding = a().offerFood('ninjin', petId: partner);
      final switching = a().setPartner(raising);
      expect((await feeding).ok, isTrue);
      expect(await switching, isTrue);
      expect(snap().pet.id, raising, reason: 'パートナーは替わった');
      expect(pet(partner).affinity, greaterThan(p0.affinity));
      expect(pet(raising).affinity, r0.affinity, reason: '替わった先にはあげない');
    });

    testWidgets('画面の流れ：押した瞬間の子に決め、結果も同じ子で作る', (t) async {
      await t.runAsync(() async {
        await start();
        await store().debugAddFood('ninjin');
      });
      late WidgetRef ref;
      late BuildContext ctx;
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Consumer(
              builder: (context, r, _) {
                ref = r;
                ctx = context;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      final r0 = pet(raising), p0 = pet(partner);
      final view = await t.runAsync(() async {
        final f = giveFood(ctx, ref, findFoodById('ninjin')!, petId: raising);
        // あげている途中で、パートナーを替える
        await a().setPartner(raising);
        return f;
      });
      expect(view!.status, FeedStatus.fed);
      expect(pet(raising).affinity, greaterThan(r0.affinity));
      expect(pet(partner).affinity, p0.affinity);
      expect(snap().pet.id, raising, reason: 'パートナーは替わった');
      expect(foods('ninjin'), 0);
      // いない子：何も減らさない
      await t.runAsync(() => store().debugAddFood('ninjin'));
      final none = await t.runAsync(
        () => giveFood(ctx, ref, findFoodById('ninjin')!, petId: 'no_such_pet'),
      );
      expect(none!.status, FeedStatus.unavailable);
      expect(foods('ninjin'), 1);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('名前', () {
    test('指定した子だけ変わる。いない子なら null で、だれも変えない', () async {
      await start();
      final pName = pet(partner).name;
      expect(await a().renamePet('ぽち', petId: raising), 'ぽち');
      expect(pet(raising).name, 'ぽち');
      expect(pet(partner).name, pName);
      final names = {for (final p in snap().pets) p.id: p.name};
      expect(await a().renamePet('たま', petId: 'no_such_pet'), isNull);
      expect({for (final p in snap().pets) p.id: p.name}, names);
      expect(await a().renamePet('みけ'), 'みけ', reason: 'ID なしはパートナー');
      expect(pet(partner).name, 'みけ');
    });
  });

  group('歩数・どうぐは変えない', () {
    test('歩数はパートナーにだけ入る（ほかの子に重ねて入らない）', () async {
      await start();
      final r0 = pet(raising).energy, f0 = pet(free).energy;
      final p0 = pet(partner).energy;
      health.setSuccess(3000);
      await a().sync(SyncReason.launch);
      expect(pet(partner).energy, greaterThan(p0));
      expect(pet(raising).energy, r0);
      expect(pet(free).energy, f0);
      // 同じ歩数で同期しなおしても増えない
      final p1 = pet(partner).energy;
      await a().sync(SyncReason.launch);
      expect(pet(partner).energy, p1);
    });
  });

  group('変身の期限（全員）', () {
    Future<void> transform(String id, DateTime until) =>
        store().db.rawDatabase.update(
          'pets',
          {'form': 'fairy', 'form_until': until.toIso8601String()},
          where: 'id = ?',
          whereArgs: [id],
        );

    test('育てている子・島の子も、期限が過ぎたら戻る。ほかは変えない。二重に戻さない', () async {
      await start();
      await store().debugAddFood('ninjin');
      final until = clock.now.add(const Duration(days: 3));
      await transform(raising, until);
      await transform(free, until);
      await transform(partner, until.add(const Duration(days: 2)));
      await store().reload();
      final before = {for (final p in snap().pets) p.id: p};

      // 期限前は何もしない
      expect(await a().refreshPetForm(), isFalse);
      expect(pet(raising).form, 'fairy');

      clock.advance(const Duration(days: 3, minutes: 1));
      final both = await Future.wait([
        a().refreshPetForm(),
        a().refreshPetForm(),
      ]);
      expect(both.where((x) => x), hasLength(1), reason: '同時に呼んでも 1 回だけ');
      expect(pet(raising).form, 'normal');
      expect(pet(free).form, 'normal');
      expect(pet(partner).form, 'fairy', reason: 'まだ期限前');
      for (final id in [raising, free, partner]) {
        final b = before[id]!, n = pet(id);
        expect(n.affinity, b.affinity);
        expect(n.energy, b.energy);
        expect(n.stage, b.stage);
        expect(n.isPartner, b.isPartner);
        expect(n.freeSince, b.freeSince);
      }
      expect(foods('ninjin'), 1);
      expect(await a().refreshPetForm(), isFalse, reason: 'もう戻した');

      clock.advance(const Duration(days: 2));
      expect(await a().refreshPetForm(), isTrue);
      expect(snap().pet.isTransformed, isFalse);
    });

    test('同期（起動・復帰）でも戻る', () async {
      await start();
      await transform(raising, clock.now.add(const Duration(days: 3)));
      await store().reload();
      clock.advance(const Duration(days: 4));
      await a().sync(SyncReason.resume);
      expect(pet(raising).form, 'normal');
    });
  });

  group('ホームで見ている子', () {
    test('まだいつもパートナー。いない子・島の子を指しても、パートナー', () async {
      await start();
      expect(c.read(viewedPetIdProvider), isNull);
      expect(c.read(homePetProvider).id, partner);
      c.read(viewedPetIdProvider.notifier).state = raising;
      expect(c.read(homePetProvider).id, raising);
      for (final id in [free, 'no_such_pet']) {
        c.read(viewedPetIdProvider.notifier).state = id;
        expect(c.read(homePetProvider).id, partner, reason: id);
      }
    });
  });
}
