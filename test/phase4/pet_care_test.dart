// Phase 4n：育成枠・島への送り出し・再お迎え・図鑑のネタバレ防止（報告書 102）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/dev_sandbox.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/items/special_items.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/pet_care.dart';
import 'package:walk_pet/domain/pets/satiety.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/pets_screen.dart';
import 'package:walk_pet/presentation/screens/game/profile_screen.dart';
import 'package:walk_pet/presentation/screens/game/zukan_screen.dart';
import 'package:walk_pet/presentation/screens/island/island_items.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

final _t0 = DateTime(2026, 12, 12, 12);

PetGrowth _pet(
  String id, {
  bool partner = false,
  bool free = false,
  GrowthStage stage = GrowthStage.adult,
}) => PetGrowth(
  id: id,
  speciesId: 'ashipo',
  name: 'ＷＷＷＷＷＷＷＷ$id',
  stage: stage,
  branch: null,
  energy: 90000,
  affinity: 33,
  stageSeen: stage,
  isPartner: partner,
  form: 'normal',
  createdAt: '2026-12-01',
  satiety: 80,
  satietyAt: _t0,
  freeSince: free ? _t0 : null,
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
    int raising() => PetCare.raising(pets());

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

    test('枠は 5（たまご・パートナーも入る）。いっぱいなら新しいたまごを迎えない', () async {
      for (var i = 0; i < 3; i++) {
        await addResident();
      }
      expect(raising(), 4);
      expect(await actions().adoptEgg('arukinoko', 'きのこ'), isNotNull);
      expect(raising(), 5, reason: 'たまごも 1 匹');
      await store().debugSetGrowth(GrowthStage.adult, null);
      expect(await actions().adoptEgg('arukinoko', 'ろくばんめ'), isNull);
      expect(pets().length, 5);
      // 1 匹を送り出せば迎えられる（自動では送り出さない）
      final id = pets().firstWhere((p) => !p.isPartner).id;
      expect(await actions().sendToIsland(id), isNull);
      expect(raising(), 4);
      expect(await actions().adoptEgg('arukinoko', 'ろくばんめ'), isNotNull);
      expect(raising(), 5);
      expect(pets().length, 6);
    });

    test('前から枠より多い人：そのまま。送り出しはでき、お迎え・たまごだけ待つ', () async {
      final ids = [for (var i = 0; i < 6; i++) await addResident()];
      await relaunch();
      expect(raising(), 7);
      expect(PetCare.free(pets()), 0, reason: '自動で自由住人にしない');
      expect(await actions().adoptEgg('arukinoko', 'x'), isNull);
      expect(await actions().setPartner(ids.first), isTrue, reason: '交代は自由');
      expect(await actions().sendToIsland(ids[1]), isNull);
      expect(await actions().welcomeBack(ids[1]), PetCareBlock.full);
      expect(raising(), 6);
    });

    test('送り出せない：パートナー・育成途中・たまご・もう送り出した子・いない子', () async {
      expect(await actions().sendToIsland(partner().id), PetCareBlock.partner);
      final a = await addResident();
      expect(await actions().adoptEgg('arukinoko', 'たまご'), isNotNull);
      final egg = partner().id;
      expect(await actions().sendToIsland(egg), PetCareBlock.notGrown);
      await store().setPartner(a);
      expect(
        await actions().sendToIsland(egg),
        PetCareBlock.notGrown,
        reason: 'パートナーでなくても、たまごは対象外',
      );
      await store().setPartner(egg);
      expect(await actions().sendToIsland(a), isNull);
      expect(await actions().sendToIsland(a), PetCareBlock.already);
      expect(await actions().sendToIsland('いない'), PetCareBlock.notFound);
      expect(
        PetCare.sendBlock(_pet('x'), 1),
        PetCareBlock.lastOne,
        reason: '最後の 1 匹',
      );
    });

    test('ID・名前・段階・分岐・エネルギー・なかよし度・図鑑・達成はそのまま（再起動しても）', () async {
      final id = await addResident();
      await store().pat(id);
      final before = pet(id);
      final found = store().snapshot.discoveries;
      final done = {for (final a in store().snapshot.achievements) a.id};
      void same() {
        final p = pet(id);
        expect(p.name, before.name);
        expect(p.speciesId, before.speciesId);
        expect(p.stage, before.stage);
        expect(p.branch, before.branch);
        expect(p.energy, before.energy);
        expect(p.affinity, before.affinity);
        expect(p.createdAt, before.createdAt);
        expect(store().snapshot.discoveries, containsAll(found));
        expect({
          for (final a in store().snapshot.achievements) a.id,
        }, containsAll(done));
      }

      expect(await actions().sendToIsland(id), isNull);
      await relaunch();
      expect(pet(id).isFree, isTrue);
      same();
      final items = store().snapshot.specialItems;
      expect(await actions().welcomeBack(id), isNull);
      await relaunch();
      expect(pet(id).isFree, isFalse);
      expect(partner().id, isNot(id), reason: 'パートナーは変わらない');
      same();
      expect(store().snapshot.specialItems, items, reason: 'ごほうびは増えない');
    });

    test('連打：同時に何回呼んでも 1 回だけ。枠も超えない', () async {
      final free = [for (var i = 0; i < 3; i++) await addResident()];
      final r = await Future.wait([
        for (var i = 0; i < 5; i++) store().sendToIsland(free.first),
      ]);
      expect(r.where((b) => b == null).length, 1);
      for (final id in free.skip(1)) {
        await store().sendToIsland(id);
      }
      for (var i = 0; i < 3; i++) {
        await addResident();
      }
      expect(raising(), 4);
      final w = await Future.wait([
        for (final id in free) store().welcomeBack(id),
      ]);
      expect(w.where((b) => b == null).length, 1);
      expect(raising(), 5);
    });

    test('自由住人：パートナーにできない・歩数で育たない・おなかがすかない', () async {
      final id = await addResident();
      await store().debugSetSatiety(55, petId: id);
      expect(await actions().sendToIsland(id), isNull);
      expect(await actions().setPartner(id), isFalse);
      expect(partner().id, isNot(id));
      final energy = pet(id).energy;
      health.steps = 5000;
      await actions().sync(SyncReason.launch);
      expect(pet(id).energy, energy);
      clock.advance(const Duration(days: 30));
      expect(Satiety.now(pet(id), clock.now), 80);
      expect(await actions().welcomeBack(id), isNull);
      expect(Satiety.now(pet(id), clock.now), 80, reason: '空腹で戻らない');
    });

    test('自由住人とのふれあい：なでる・おくりものは、いつもの決まり。たべもの・ごはんはパートナーだけ', () async {
      final id = await addResident();
      await actions().sendToIsland(id);
      final before = pet(id).affinity;
      expect((await store().pat(id))?.gained, isTrue);
      expect(pet(id).affinity, before + 1);
      String material(MaterialUse use) =>
          IslandCatalog.materials.firstWhere((m) => m.use == use).id;
      await store().debugAddIslandItem(material(MaterialUse.gift), 1);
      await store().debugAddIslandItem(material(MaterialUse.food), 1);
      expect(
        await store().useIslandItem(material(MaterialUse.gift), id),
        isNotNull,
      );
      expect(pet(id).affinity, greaterThan(before + 1));
      expect(
        await store().useIslandItem(material(MaterialUse.food), id),
        isNull,
      );
    });

    test('探索：自由住人が増えても回数は同じ。作った結果は送り出しで変わらない', () async {
      final ids = [for (var i = 0; i < 4; i++) await addResident()];
      health.steps = 30000;
      await actions().sync(SyncReason.launch);
      final finds = store().snapshot.islandFinds;
      expect(finds.length, IslandConfig.current.maxSlotsPerDay);
      List<String> sig() => [
        for (final f in store().snapshot.islandFinds)
          '${f.date}/${f.slot}/${f.petName}/${f.materialId}/${f.count}',
      ];
      final before = sig();
      for (final id in ids) {
        expect(await actions().sendToIsland(id), isNull);
      }
      for (var i = 0; i < 4; i++) {
        await addResident();
      }
      await relaunch();
      await actions().sync(SyncReason.launch);
      expect(sig(), before);
    });

    test('育成ブースト：送り出すと止まり、別の子に使える。お迎え後パートナーに戻すと続き', () async {
      final a = partner().id;
      final b = await addResident();
      await actions().sync(SyncReason.launch); // 今日の歩数を確認できている状態
      await store().debugAddSpecialItem('boost_shoes', 3);
      await actions().useSpecialItem('boost_shoes');
      health.steps = 1000;
      await actions().sync(SyncReason.launch);
      ActiveBoost? of(String id) =>
          store().snapshot.boosts.where((x) => x.petId == id).firstOrNull;
      expect(of(a)!.used, 1000);
      await actions().setPartner(b);
      expect(
        (await actions().useSpecialItem('boost_shoes')).status,
        ItemUseStatus.alreadyActive,
        reason: '育成中の子に使っているあいだは、これまでどおり',
      );
      expect(await actions().sendToIsland(a), isNull);
      health.steps = 1500;
      await actions().sync(SyncReason.launch);
      expect(of(a)!.used, 1000, reason: '止まっている');
      expect(
        (await actions().useSpecialItem('boost_shoes')).status,
        ItemUseStatus.used,
      );
      health.steps = 2000;
      await actions().sync(SyncReason.launch);
      expect(of(b)!.used, 500);
      expect(of(a)!.used, 1000);
      expect(await actions().welcomeBack(a), isNull);
      await actions().setPartner(a);
      health.steps = 2700;
      await actions().sync(SyncReason.launch);
      expect(of(a)!.used, 1700, reason: '続きから');
      expect(of(b)!.used, 500);
    });

    test('達成の住人数は、育成中の住人と自由住人の両方。迎えても取り消さない・重ねて渡さない', () async {
      final ids = [for (var i = 0; i < 3; i++) await addResident()];
      for (final id in ids) {
        await actions().sendToIsland(id);
      }
      expect(c.read(achievementFactsProvider).residents, 3);
      int count() => store().snapshot.achievements
          .where((a) => a.id == 'residents_3')
          .length;
      expect(count(), 1);
      for (final id in ids) {
        await actions().welcomeBack(id);
        await actions().setPartner(id);
      }
      expect(count(), 1);
    });
  });

  group('画面', () {
    Future<void> pump(
      WidgetTester tester,
      Widget home,
      List<PetGrowth> pets, {
      Size size = const Size(390, 844),
      double scale = 1,
      bool revealOn = false,
    }) async {
      final clock = FakeClock(_t0)..install();
      addTearDown(clock.uninstall);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final prefs = await preparePrefs({});
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            petsProvider.overrideWithValue(pets),
            growthProvider.overrideWithValue(pets.first),
            growthSupportedProvider.overrideWithValue(true),
            discoveriesProvider.overrideWithValue(const {}),
            islandProvider.overrideWithValue(const IslandState()),
            islandItemsProvider.overrideWithValue(const {}),
            boostsProvider.overrideWithValue(const []),
            if (revealOn) revealSwitchProvider.overrideWith((ref) => true),
          ],
          child: MaterialApp(
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(
                c,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: home,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    final full = [
      _pet('a', partner: true),
      for (final i in ['b', 'c', 'd', 'e']) _pet(i),
      _pet('f', free: true),
    ];

    for (final scale in [1.0, 2.0]) {
      testWidgets('なかま：区分と数。320 幅・文字 $scale 倍でもはみ出さない。いっぱいなら説明', (
        tester,
      ) async {
        await pump(
          tester,
          const PetsScreen(),
          full,
          size: const Size(320, 4000),
          scale: scale,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('育成中のなかま  5 / 5'), findsOneWidget);
        expect(find.text('島で自由に暮らす仲間  1匹'), findsOneWidget);
        expect(find.text('この子とおさんぽする'), findsNWidgets(4));
        expect(find.byKey(const Key('welcome-f')), findsOneWidget);
        await tester.tap(find.byKey(const Key('adopt-egg')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('slots-full')), findsOneWidget);
      });
    }

    testWidgets('プロフィール：送り出しは育成中のおとなだけ。自由住人は会いに行く・お迎え', (tester) async {
      Future<void> open(PetGrowth p) => pump(
        tester,
        ProfileScreen(speciesId: p.speciesId, petId: p.id),
        [if (!p.isPartner) _pet('z', partner: true), p],
        size: const Size(390, 3000),
      );
      final send = find.byKey(const Key('care-send'));
      final welcome = find.byKey(const Key('care-welcome'));
      await open(_pet('a', partner: true));
      expect(send, findsNothing);
      expect(find.text(PetCareBlock.partner.message), findsOneWidget);
      await open(_pet('b', stage: GrowthStage.child));
      expect(send, findsNothing);
      await open(_pet('b', free: true));
      expect(welcome, findsOneWidget);
      expect(find.byKey(const Key('care-visit')), findsOneWidget);
      expect(find.byKey(const Key('status-satiety')), findsNothing);
      await open(_pet('b'));
      expect(send, findsOneWidget);
      expect(welcome, findsNothing);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('send-ok')), findsOneWidget);
      await tester.tap(find.byKey(const Key('send-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sent-to-island')), findsNothing);
    });

    testWidgets('住人の画面からも操作できる（小さい画面・文字 2 倍）', (tester) async {
      await pump(
        tester,
        Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showResidentSheet(context, ref, full.last),
              child: const Text('go'),
            ),
          ),
        ),
        full,
        size: const Size(320, 568),
        scale: 2,
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('resident-pet')), findsOneWidget);
      expect(find.byKey(const Key('care-welcome')), findsOneWidget);
    });

    testWidgets('図鑑「全部見る」：開発用データだけ。ふだんのデータでは、値が ON でも見せない', (tester) async {
      addTearDown(() => DevSandbox.active.value = false);
      final pets = [_pet('a', partner: true)];
      DevSandbox.active.value = false;
      await pump(tester, const ZukanScreen(), pets, revealOn: true);
      expect(find.byKey(const Key('zukan-reveal-all')), findsNothing);
      expect(find.text('全部見る'), findsNothing);
      expect(find.text('あしぽ'), findsNothing);
      expect(find.text('？？？'), findsWidgets);
      DevSandbox.active.value = true;
      await pump(tester, const ZukanScreen(), pets);
      expect(find.text('あしぽ'), findsNothing, reason: 'はじめは OFF');
      await tester.tap(find.byKey(const Key('zukan-reveal-all')));
      await tester.pump();
      expect(find.text('あしぽ'), findsOneWidget);
    });
  });
}
