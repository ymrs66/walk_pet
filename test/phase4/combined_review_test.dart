// Phase 4i〜4n の組み合わせの検証（報告書 103）。1 つずつの機能のテストは各 Phase のファイルにある
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/dev_sandbox.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/achievements/achievements.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/items/special_items.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/pet_care.dart';
import 'package:walk_pet/domain/pets/satiety.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/screens/game/zukan_screen.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

final _t0 = DateTime(2026, 12, 12, 12);

PetGrowth _pet(String id, {bool partner = false, bool free = false}) =>
    PetGrowth(
      id: id,
      speciesId: 'ashipo',
      name: id,
      stage: GrowthStage.adult,
      branch: null,
      energy: 90000,
      affinity: 33,
      stageSeen: GrowthStage.adult,
      isPartner: partner,
      form: 'normal',
      createdAt: '2026-12-01',
      satiety: 80,
      satietyAt: _t0,
      freeSince: free ? _t0 : null,
    );

ActiveBoost _boost(int id, String? petId, {String item = 'boost_shoes'}) =>
    ActiveBoost(
      id: id,
      itemId: item,
      effect: SpecialItems.byId(item)!.effect,
      total: 3000,
      used: 1000 * id,
      rate: 200,
      startDate: '2026-12-12',
      petId: petId,
      ended: false,
    );

void main() {
  group('SQLite', () {
    late FakeClock clock;
    late FakeHealthRepository health;
    late SharedPreferences prefs;
    late StorageLocations loc;
    late ProviderContainer c;

    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
    GameActions actions() => c.read(gameActionsProvider);
    List<PetGrowth> pets() => store().snapshot.pets;
    PetGrowth pet(String id) => pets().firstWhere((p) => p.id == id);
    PetGrowth partner() => store().snapshot.growth;

    Future<void> relaunch() async {
      await closeDbContainer(c);
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    Future<String> addResident([String species = 'ashipo']) async {
      final before = {for (final p in pets()) p.id};
      await store().debugAddResident(species);
      return pets().firstWhere((p) => !before.contains(p.id)).id;
    }

    setUp(() async {
      clock = FakeClock(_t0)..install();
      addTearDown(clock.uninstall);
      prefs = await preparePrefs({});
      loc = await tempLocations();
      health = FakeHealthRepository(steps: 0);
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
      await store().debugSetGrowth(GrowthStage.adult, 'wander');
    });

    test('空腹の住人：交代・送り出し・お迎え・時間経過・再起動をつないでも、値が飛ばない', () async {
      final a = partner().id;
      final b = await addResident();
      await store().debugSetSatiety(60, petId: a);
      await store().debugSetSatiety(60, petId: b);
      clock.advance(const Duration(hours: 10));
      int of(String id) => Satiety.now(pet(id), clock.now);
      expect(of(a), 30, reason: 'パートナー：1 時間に 3');
      expect(of(b), 50, reason: '育成中の住人：50 まで');
      expect(await actions().setPartner(b), isTrue);
      expect(of(b), 50, reason: '交代したとたんに減らない');
      expect(of(a), 50, reason: '島では じぶんでも食べる');
      expect(await actions().sendToIsland(a), isNull);
      expect(of(a), Satiety.initial);
      await relaunch();
      clock.advance(const Duration(days: 20));
      expect(of(a), Satiety.initial, reason: '自由住人は減らない');
      expect(of(b), 0);
      expect(await actions().welcomeBack(a), isNull);
      expect(of(a), Satiety.initial, reason: 'お迎えした直後に空腹にならない');
      clock.advance(const Duration(hours: 1));
      expect(of(a), 77, reason: 'お迎えした時刻から、また減りはじめる');
    });

    test('送り出す直前までの歩数は その子に 1 回だけ。送り出したあとの歩数は入らない', () async {
      final a = partner().id;
      final b = await addResident();
      health.steps = 2000;
      await actions().sync(SyncReason.launch);
      health.steps = 3500; // 交代の前に歩いた分（まだ同期していない）
      final before = pet(a).energy;
      expect(await actions().setPartner(b), isTrue);
      expect(pet(a).energy, before + 1500);
      expect(await actions().sendToIsland(a), isNull);
      health.steps = 5000;
      await actions().sync(SyncReason.launch);
      await relaunch();
      await actions().sync(SyncReason.launch);
      expect(pet(a).energy, before + 1500);
      expect(pet(b).energy, GrowthConfig.current.adult + 1500);
    });

    test('全種族：公開する種族が増えても、前の発見・達成・ごほうびは変わらない。重ねて渡さない', () async {
      final done = {'species_3', 'species_all'};
      AchievementFacts facts(int pool, int have) {
        final ids = [for (final s in SpeciesCatalog.all) s.id];
        return AchievementFacts(
          speciesPool: ids.take(pool).toSet(),
          pets: [
            for (final id in ids.take(have))
              PetFact(
                speciesId: id,
                stage: GrowthStage.adult,
                affinity: 0,
                isPartner: false,
              ),
          ],
        );
      }

      // 4 種族公開で全部そろえた → 認定。6 種族に増えると条件は足りないが、達成ずみは残る
      expect(Achievements.metIds(facts(4, 4)), containsAll(done));
      expect(Achievements.metIds(facts(6, 4)), isNot(contains('species_all')));
      expect(
        Achievements.shown(facts(6, 4), done).map((a) => a.id),
        contains('species_all'),
      );
      // 5 種族のときは「5種族」と同じ条件なので出さないが、達成ずみの人には出しつづける
      expect(
        Achievements.shown(facts(5, 4), done).map((a) => a.id),
        contains('species_all'),
      );

      // DB：3 種族をそろえて認定 → 何度書き込んでもごほうびは 1 回
      await addResident('arukinoko');
      await addResident('ashipo');
      List<String> ids() => [for (final a in store().snapshot.achievements) a.id];
      expect(ids().where((x) => x == 'species_3'), hasLength(1));
      final items = store().snapshot.specialItems;
      final found = store().snapshot.discoveries;
      for (final p in pets().where((p) => !p.isPartner).toList()) {
        await actions().sendToIsland(p.id);
        await actions().welcomeBack(p.id);
      }
      await relaunch();
      await actions().sync(SyncReason.launch);
      expect(ids().toSet().length, ids().length);
      expect(store().snapshot.specialItems, items);
      expect(store().snapshot.discoveries, containsAll(found));
    });

    test('自由住人が 30 匹いても、探索の回数は 1 日の上限のまま。同じ日に作り直さない', () async {
      for (var i = 0; i < 30; i++) {
        expect(await actions().sendToIsland(await addResident()), isNull);
      }
      health.steps = 60000;
      await actions().sync(SyncReason.launch);
      final n = store().snapshot.islandFinds.length;
      expect(n, IslandConfig.current.maxSlotsPerDay);
      for (var i = 0; i < 3; i++) {
        await relaunch();
        await actions().sync(SyncReason.launch);
      }
      expect(store().snapshot.islandFinds.length, n);
      await actions().claimIslandFinds();
      final items = store().snapshot.islandItems;
      await actions().claimIslandFinds();
      expect(store().snapshot.islandItems, items, reason: '受け取りは 1 回だけ');
    });

    test('どうぐを使った子を送り出し、別の子にも使い、両方そろっても 1 歩が 2 重に効かない', () async {
      final a = partner().id;
      final b = await addResident();
      await actions().sync(SyncReason.launch);
      await store().debugAddSpecialItem('boost_shoes', 3);
      await actions().useSpecialItem('boost_shoes');
      await actions().setPartner(b);
      await actions().sendToIsland(a);
      expect(
        (await actions().useSpecialItem('boost_shoes')).status,
        ItemUseStatus.used,
      );
      expect(await actions().welcomeBack(a), isNull);
      // a・b の両方に効果が残っている。3 つ目は使えない（効果が切れるまで待つ）
      final have = store().snapshot.specialItems['boost_shoes'];
      expect(
        (await actions().useSpecialItem('boost_shoes')).status,
        ItemUseStatus.alreadyActive,
      );
      expect(store().snapshot.specialItems['boost_shoes'], have);
      final (ea, eb) = (pet(a).energy, pet(b).energy);
      health.steps = 1000;
      await actions().sync(SyncReason.launch);
      expect(pet(a).energy, ea, reason: 'パートナーでない子には入らない');
      expect(pet(b).energy, eb + 2000, reason: '2 倍は 1 つ分だけ');
      await relaunch();
      expect(store().snapshot.boosts.where((x) => !x.ended), hasLength(2));
    });

    // 思いつかない順番の組み合わせを、決まった種の乱数で 600 手。どの手のあとでも守る決まりを確かめる
    for (final seed in [1, 2, 3]) {
      test('でたらめな順番の操作（種 $seed）：どの時点でも決まりを守り、何も消えない', () async {
        final r = Random(seed);
        await store().debugAddSpecialItem('boost_shoes', 30);
        for (final f in ['kinomi', 'ninjin', 'osakana']) {
          for (var i = 0; i < 20; i++) {
            await store().debugAddFood(f);
          }
        }
        var steps = 0;
        final did = <String, int>{};
        void count(String k, bool ok) =>
            did[k] = (did[k] ?? 0) + (ok ? 1 : 0);
        var prev = store().snapshot;
        String any() => pets()[r.nextInt(pets().length)].id;
        for (var i = 0; i < 200; i++) {
          final op = r.nextInt(14);
          final rewound = op == 12;
          switch (op) {
            case 0 || 1:
              count('交代', await actions().setPartner(any()));
            case 2 || 3:
              count('送り出し', await actions().sendToIsland(any()) == null);
            case 4 || 5:
              count('お迎え', await actions().welcomeBack(any()) == null);
            case 6:
              final egg = await actions().adoptEgg(
                ['sanpodori', 'ashipo', 'arukinoko', 'fairy'][r.nextInt(4)],
                'こ$i',
              );
              count('たまご', egg != null);
            case 7:
              await actions().feedPet(
                ['kinomi', 'ninjin', 'osakana'][r.nextInt(3)],
              );
            case 8:
              final used = await actions().useSpecialItem('boost_shoes');
              count('どうぐ', used.status == ItemUseStatus.used);
            case 9:
              await actions().pat(any());
            case 10:
              steps += r.nextInt(2500);
              health.steps = steps;
              await actions().sync(SyncReason.resume);
            case 11:
              clock.advance(Duration(minutes: r.nextInt(600)));
              if (ymd(clock.now) != prev.rewardState.date) steps = 0;
              health.steps = steps;
              await actions().sync(SyncReason.resume);
            case 12: // 端末の時刻を戻して、また進める
              final back = clock.now;
              clock.advance(const Duration(minutes: -50));
              await actions().pat(any());
              clock.setTo(back);
            case 13:
              if (r.nextInt(3) == 0) await store().debugAddEnergy(30000);
              if (r.nextInt(4) == 0) await relaunch();
          }
          final s = store().snapshot;
          final why = '種 $seed・$i 手目・操作 $op';
          expect(s.pets.where((p) => p.isPartner), hasLength(1), reason: why);
          expect(s.growth.isFree, isFalse, reason: why);
          expect(PetCare.raising(s.pets), inInclusiveRange(1, 5), reason: why);
          for (final p in prev.pets) {
            final now = s.pets.where((x) => x.id == p.id).firstOrNull;
            expect(now, isNotNull, reason: '$why：消えない');
            expect(now!.name, p.name, reason: why);
            expect(now.energy, greaterThanOrEqualTo(p.energy), reason: why);
            expect(
              now.stage.index,
              greaterThanOrEqualTo(p.stage.index),
              reason: why,
            );
            expect(now.affinity, greaterThanOrEqualTo(0), reason: why);
            expect(
              Satiety.now(now, clock.now),
              inInclusiveRange(0, 100),
              reason: why,
            );
            if (p.isFree && now.isFree) {
              expect(now.energy, p.energy, reason: '$why：自由住人は育たない');
            }
          }
          expect(s.discoveries, containsAll(prev.discoveries), reason: why);
          final done = [for (final a in s.achievements) a.id];
          expect(done.toSet().length, done.length, reason: why);
          expect(
            done,
            containsAll([for (final a in prev.achievements) a.id]),
            reason: why,
          );
          expect(
            s.inventory.every((x) => x.count >= 0) &&
                s.specialItems.values.every((n) => n >= 0),
            isTrue,
            reason: why,
          );
          final active = [
            for (final b in s.boosts)
              if (!b.ended) '${b.effect}/${b.petId}',
          ];
          expect(active.toSet().length, active.length, reason: why);
          if (!rewound) {
            final perDay = <String, int>{};
            for (final f in s.islandFinds) {
              perDay[f.date] = (perDay[f.date] ?? 0) + 1;
            }
            expect(
              perDay.values.every(
                (n) => n <= IslandConfig.current.maxSlotsPerDay,
              ),
              isTrue,
              reason: why,
            );
          }
          prev = s;
        }
        for (final k in ['交代', '送り出し', 'お迎え', 'たまご', 'どうぐ']) {
          expect(did[k], greaterThan(0), reason: '$k が 1 回も成功していない：$did');
        }
        printOnFailure('$did');
        // 再起動しても、画面で見ていた内容と同じ
        final names = {for (final p in pets()) p.id: (p.name, p.energy, p.isFree)};
        await relaunch();
        expect({
          for (final p in pets()) p.id: (p.name, p.energy, p.isFree),
        }, names);
      });
    }
  });

  group('画面', () {
    Future<void> pump(
      WidgetTester tester,
      Widget home, {
      List<ActiveBoost> boosts = const [],
      Set<String> found = const {},
      bool reveal = false,
    }) async {
      final clock = FakeClock(_t0)..install();
      addTearDown(clock.uninstall);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final prefs = await preparePrefs({});
      final pets = [_pet('a', partner: true), _pet('b', free: true)];
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            healthRepositoryProvider.overrideWithValue(
              FakeHealthRepository(steps: 3500),
            ),
            petsProvider.overrideWithValue(pets),
            growthProvider.overrideWithValue(pets.first),
            growthSupportedProvider.overrideWithValue(true),
            discoveriesProvider.overrideWithValue(found),
            boostsProvider.overrideWithValue(boosts),
            dayPhaseOverrideProvider.overrideWith((ref) => DayPhase.day),
            if (reveal) revealSwitchProvider.overrideWith((ref) => true),
          ],
          child: MaterialApp(home: home),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('ホームのどうぐ表示：送り出した子と両方に使っていても、いまのパートナーの分だけ', (
      tester,
    ) async {
      await pump(
        tester,
        GameHomeShell(
          adsReady: false,
          onWatchRewarded: () async {},
          onShowSouvenirs: () async {},
          onRequestPermission: () async {},
        ),
        boosts: [
          _boost(1, 'b'),
          _boost(2, 'a'),
          _boost(1, null, item: 'magic_compass'),
        ],
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('boost-chip-boost_shoes')), findsOneWidget);
      expect(find.textContaining('1,000'), findsOneWidget, reason: 'a の残り');
      expect(find.byKey(const Key('boost-chip-magic_compass')), findsOneWidget);
    });

    testWidgets('ふだんの図鑑：公開前の種族は、総数・影絵・名前のどれにも出ない（発見の記録があっても）', (
      tester,
    ) async {
      final released = SpeciesCatalog.released.length;
      final found = {
        DiscoveryKey.species('sanpodori'),
        DiscoveryKey.species('fairy'),
      };
      await pump(tester, const ZukanScreen(), found: found, reveal: true);
      expect(find.text('図鑑  1 / $released'), findsOneWidget);
      expect(find.text(SpeciesCatalog.byId('fairy').name), findsNothing);
      expect(find.text('？？？'), findsWidgets, reason: '公開中の未発見は残る');
      expect(find.byKey(const Key('zukan-reveal-all')), findsNothing);

      DevSandbox.active.value = true;
      addTearDown(() => DevSandbox.active.value = false);
      await pump(tester, const ZukanScreen(), found: found);
      expect(
        find.text('図鑑  2 / ${SpeciesCatalog.all.length}'),
        findsOneWidget,
        reason: '開発用データでは 11 種族',
      );
    });
  });
}
