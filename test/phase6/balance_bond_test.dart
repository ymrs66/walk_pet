// Phase 6-3a〜c：発見の確率・何も見つからない探索の保存・プレゼントの好み・仲良しボーナス・
// 「最高の相棒」の演出の印・DB 版 11 への更新。
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/db/transfer_file.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/island/material_guide.dart';
import 'package:walk_pet/domain/items/special_items.dart';
import 'package:walk_pet/domain/pets/bond.dart';
import 'package:walk_pet/domain/pets/gift_taste.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

String _date(int i) =>
    DateTime.utc(2027, 1, 1 + i).toIso8601String().substring(0, 10);

const _allAreas = {'meadow', 'forest', 'river', 'hill', 'cape', 'lighthouse'};

List<ExplorationFind> _explore(
  List<String> species, {
  int days = 3000,
  int steps = 10000,
  int affinity = 0,
  Set<String> areas = const {'meadow'},
  double? baseFind,
}) => [
  for (var i = 0; i < days; i++)
    ...IslandExploration.explore(
      date: _date(i),
      steps: steps,
      unlocked: areas,
      baseFind: baseFind,
      explorers: [
        for (final (k, s) in species.indexed)
          IslandExplorer(
            id: 'p$k',
            name: 'ペット$k',
            speciesId: s,
            stage: GrowthStage.adult,
            affinity: affinity,
          ),
      ],
    ),
];

int _items(Iterable<ExplorationFind> f) => f.fold(0, (n, x) => n + x.count);

void main() {
  group('6-3a 発見の確率', () {
    test('1 日 1 万歩で平均 1〜2 個。5 回の上限・2,000 歩ごとは変わらない', () {
      for (final s in ['sanpodori', 'ashipo', 'arukinoko']) {
        for (final areas in [
          {'meadow'},
          _allAreas,
        ]) {
          final f = _explore([s], areas: areas);
          expect(f, hasLength(3000 * 5), reason: '探索の回数は減らない');
          expect(_items(f) / 3000, inInclusiveRange(1.0, 2.0), reason: s);
        }
      }
      expect(_explore(['ashipo'], days: 1, steps: 1999), isEmpty);
      expect(_explore(['ashipo'], days: 1, steps: 5000), hasLength(2));
      expect(_explore(['ashipo'], days: 1, steps: 99999), hasLength(5));
    });

    test('なかよし度のボーナス：25% → 最大 37.5%。上限を超えない', () {
      double p(int a) => IslandBalance.findChance(affinity: a);
      expect(p(0), 0.25);
      expect(p(29), 0.25);
      expect(p(30), closeTo(0.30, 1e-9));
      expect(p(60), closeTo(0.325, 1e-9));
      expect(p(100), closeTo(0.375, 1e-9));
      expect(p(9999), closeTo(0.375, 1e-9), reason: 'いくら上げても同じ');
      expect(
        IslandBalance.findChance(
          affinity: 100,
          abilityTimes: 1.1,
          atFavorite: true,
          withNakayoshi: true,
        ),
        IslandBalance.maxFind,
        reason: '全部重なっても半分まで',
      );
    });

    test('ボーナスは探索に行った子のなかよし度だけ（仲間の分は足さない）', () {
      List<ExplorationFind> run(int other) => IslandExploration.explore(
        date: '2027-01-01',
        steps: 10000,
        unlocked: {'meadow'},
        explorers: [
          const IslandExplorer(
            id: 'a',
            name: 'a',
            speciesId: 'ashipo',
            stage: GrowthStage.adult,
          ),
          IslandExplorer(
            id: 'b',
            name: 'b',
            speciesId: 'ashipo',
            stage: GrowthStage.adult,
            affinity: other,
          ),
        ],
      );
      final low = run(0);
      final high = run(100);
      for (final (i, f) in low.indexed) {
        expect(high[i].explorerId, f.explorerId, reason: '担当は変わらない');
        if (f.explorerId == 'a') expect(high[i].found, f.found);
      }
    });

    test('固有能力の意味が残る：さんぽどりは数、あしぽ・あるきのこはめずらしい物', () {
      double rare(String s, Set<String> a) =>
          _explore([s], areas: a).where((f) => f.rare).length / 3000;
      final tori = _explore(['sanpodori']);
      final kinoko = _explore(['arukinoko']);
      expect(_items(tori), greaterThan(_items(kinoko)));
      expect(
        rare('ashipo', {'meadow'}),
        greaterThan(rare('sanpodori', {'meadow'}) * 1.5),
      );
      expect(
        rare('arukinoko', _allAreas),
        greaterThan(rare('sanpodori', _allAreas)),
      );
    });

    test('見つからない日のことば：残念な言い方をしない・場所の名前が入る', () {
      final quiet = _explore(
        ['sanpodori', 'ashipo', 'arukinoko'],
        days: 400,
        areas: _allAreas,
      ).where((f) => !f.found).toList();
      expect(quiet.map((f) => f.story).toSet().length, greaterThan(40));
      for (final f in quiet) {
        expect(f.count, 0);
        expect(f.story, contains(f.explorerName));
        expect(f.story, contains(IslandCatalog.area(f.areaId).name));
        for (final bad in ['失敗', 'はずれ', '残念', 'ざんねん', 'だめ']) {
          expect(f.story, isNot(contains(bad)));
        }
      }
    });

    test('同じ日・同じ回は、何度計算しても同じ（途中まで作ってからでも）', () {
      List<String> sig(List<ExplorationFind> l) => [
        for (final f in l) '${f.slot}${f.materialId}${f.count}${f.story}',
      ];
      final a = _explore(['ashipo'], days: 50);
      expect(sig(_explore(['ashipo'], days: 50)), sig(a));
    });
  });

  group('6-3b 使い道・好み', () {
    test('好みの効果：+6 / +4 / +2 / +1。どれも増える。初期 3 種族に 4 段階がそろう', () {
      expect([for (final t in GiftTaste.values) t.gain], [6, 4, 2, 1]);
      final gifts = [
        for (final m in IslandCatalog.materials)
          if (m.use == MaterialUse.gift) m,
      ];
      for (final s in ['sanpodori', 'ashipo', 'arukinoko']) {
        expect(
          {for (final m in gifts) GiftTastes.of(s, m.id)},
          GiftTaste.values.toSet(),
          reason: s,
        );
      }
      for (final s in SpeciesCatalog.all) {
        for (final m in gifts) {
          expect(GiftTastes.gain(s.id, m), greaterThan(0));
        }
      }
      // 表の素材は、どれも本当に「おくりもの」
      for (final e in GiftTastes.table.entries) {
        for (final id in e.value.keys) {
          expect(
            IslandCatalog.material(id).use,
            MaterialUse.gift,
            reason: '${e.key}/$id',
          );
        }
      }
    });

    test('好みのひとことは種族・段階ごとにちがう', () {
      expect({
        for (final s in ['sanpodori', 'ashipo', 'arukinoko', 'pokke'])
          for (final t in GiftTaste.values) GiftTastes.line(s, t, 'はっぱ'),
      }, hasLength(16));
    });

    test('使い道の説明：全素材にあり、動いていない効果を書かない', () {
      for (final m in IslandCatalog.materials) {
        for (final t in [
          MaterialGuide.usage(m),
          MaterialGuide.source(m),
          MaterialGuide.place(m),
          MaterialGuide.short(m),
        ]) {
          expect(t, isNotEmpty);
          for (final later in ['交換', '家具', '準備中', '予定']) {
            expect(t, isNot(contains(later)));
          }
        }
        expect(
          MaterialGuide.effect(m) == null,
          m.use == MaterialUse.collection,
        );
      }
      expect(
        MaterialGuide.effect(IslandCatalog.material('kinomi_s')),
        contains('なかよし度 +2'),
      );
    });

    test('段階の名前と境目は、今までのハートのまま', () {
      expect(BondLevel.of(29).label, isNull);
      expect(BondLevel.of(30).label, '仲良し');
      expect(BondLevel.of(60).label, '大の仲良し');
      expect(BondLevel.of(100).label, '最高の相棒');
      expect(BondLevel.of(100).next, isNull);
      expect(BondLevel.of(59).next!.affinity, 60);
    });
  });

  group('SQLite', () {
    late FakeClock clock;
    late FakeHealthRepository health;
    late SharedPreferences prefs;
    late StorageLocations loc;
    late ProviderContainer c;

    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
    GameSnapshot snap() => store().snapshot;
    GameActions actions() => c.read(gameActionsProvider);
    Future<void> walk(int steps) async {
      health.setSuccess(steps);
      await actions().sync(SyncReason.launch);
    }

    Future<void> relaunch() async {
      await closeDbContainer(c);
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    String sig(IslandFindRecord f) =>
        '${f.date}${f.slot}${f.found}${f.materialId}${f.count}${f.claimed}${f.story}';

    setUp(() async {
      clock = FakeClock(DateTime(2026, 12, 9, 9))..install();
      addTearDown(clock.uninstall);
      addTearDown(() => IslandBalance.debugBaseFind = null);
      health = FakeHealthRepository(steps: 0);
      prefs = await preparePrefs({});
      loc = await tempLocations();
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
      await store().debugSetGrowth(GrowthStage.baby, null);
    });

    test('見つからない回も探索ずみとして残り、再起動・再同期で引き直さない', () async {
      IslandBalance.debugBaseFind = 0;
      await walk(10000);
      final before = snap().islandFinds.map(sig).toList();
      expect(before, hasLength(5));
      expect(snap().islandFinds.every((f) => !f.found), isTrue);
      expect(snap().islandFinds.every((f) => f.count == 0), isTrue);
      // あとで確率が変わっても、決まった回はそのまま
      IslandBalance.debugBaseFind = 1;
      await relaunch();
      await walk(10000);
      expect(snap().islandFinds.map(sig), before);
      expect(
        (await actions().claimIslandFinds()).isEmpty,
        isTrue,
        reason: '受け取る物はない',
      );
      expect(snap().islandItems, isEmpty);
      expect(snap().discoveries.where((k) => k == 'material:'), isEmpty);
    });

    test('素材なし＋特別などうぐ：どうぐだけ受け取れる。引き継ぎでも素材を足さない', () async {
      await store().debugExploreDays(1, 2000, gifts: true);
      var f = snap().islandFinds.single;
      if (f.found) {
        // 見つかる日なら、見つからないことにして作り直す
        await store().debugClearIslandFinds();
        IslandBalance.debugBaseFind = 0;
        await store().debugExploreDays(1, 2000, gifts: true);
        f = snap().islandFinds.single;
      }
      expect((f.found, f.giftItem, f.claimable), (false, 'lucky_clover', true));
      final moved = await TransferFile.build(store().db.reader);
      expect(moved!['island_items'], isEmpty);
      final before = snap().specialItems['lucky_clover'] ?? 0;
      final claim = await actions().claimIslandFinds();
      expect(claim.items, isEmpty);
      expect(claim.specialItems, {'lucky_clover': 1});
      expect(snap().specialItems['lucky_clover'], before + 1);
      expect(
        snap().discoveries,
        contains(SpecialItems.discoveryKey('lucky_clover')),
        reason: '図鑑にのる',
      );
    });

    test('クローバー・バッグ：見つからない回では減らず、見つかったら減る', () async {
      for (final id in ['lucky_clover', 'souvenir_bag']) {
        await store().debugAddSpecialItem(id, 1);
        expect((await actions().useSpecialItem(id)).status, ItemUseStatus.used);
      }
      ActiveBoost boost(String id) =>
          snap().boosts.firstWhere((b) => b.itemId == id);
      IslandBalance.debugBaseFind = 0;
      await walk(10000);
      expect(snap().islandFinds, hasLength(5));
      expect(boost('lucky_clover').used, 0);
      expect(boost('souvenir_bag').ended, isFalse);
      expect(snap().islandFinds.every((f) => f.boost == null), isTrue);
      clock.nextDay();
      IslandBalance.debugBaseFind = 1;
      await walk(2000);
      final f = snap().islandFinds.firstWhere((f) => f.date == '2026-12-10');
      expect(f.boost, contains('souvenir_bag'));
      expect(f.count, greaterThanOrEqualTo(2));
      expect(boost('lucky_clover').used, 1);
      expect(boost('souvenir_bag').ended, isTrue);
    });

    test('おくって判明した好みが残る（再起動・引き継ぎでも）。2 回目は「初めて」ではない', () async {
      await store().debugAddIslandItem('hane', 3);
      final pet = snap().growth;
      expect(GiftTastes.known(snap().discoveries, 'sanpodori', 'hane'), false);
      final r = (await actions().useIslandItem('hane', pet.id))!;
      expect((r.taste, r.gained, r.firstTime), (GiftTaste.love, 6, true));
      expect(snap().growth.affinity, pet.affinity + 6);
      expect(
        (await actions().useIslandItem('hane', pet.id))!.firstTime,
        isFalse,
      );
      await relaunch();
      expect(GiftTastes.known(snap().discoveries, 'sanpodori', 'hane'), true);
      expect(
        jsonEncode(await TransferFile.build(store().db.reader)),
        contains('gift:sanpodori:hane'),
      );
      // 素材・種族の発見の数にはまざらない
      expect(
        snap().discoveries.where((k) => k.startsWith('material:')),
        hasLength(1),
      );
    });

    test('最高の相棒：ペットごとに 1 回だけ。下がって戻っても、達成のごほうびも 1 回', () async {
      await store().debugSetAffinity(99);
      expect(snap().growth.bondMaxPending, isFalse);
      await store().debugSetAffinity(100);
      expect(snap().growth.bondMaxPending, isTrue);
      int rewards() => snap().specialItems['lucky_clover'] ?? 0;
      final n = rewards();
      expect(snap().achievements.map((a) => a.id), contains('affinity_max'));
      await relaunch();
      expect(snap().growth.bondMaxPending, isTrue, reason: 'まだ見ていない');
      await actions().markBondMaxSeen([snap().growth.id]);
      expect(snap().growth.bondMaxPending, isFalse);
      await store().debugSetAffinity(70);
      await store().debugSetAffinity(120);
      await relaunch();
      expect(snap().growth.bondMaxPending, isFalse);
      expect(rewards(), n);
      // 別の子は、その子の 1 回
      await store().debugAddResident('ashipo');
      final other = snap().pets.firstWhere((p) => !p.isPartner);
      expect(other.bondMaxPending, isFalse);
    });

    test('なかよし度は 100 をこえても増えつづける。ボーナスは ×1.5 のまま・減る道はない', () async {
      await store().debugSetAffinity(106);
      await store().debugAddIslandItem('hane', 1);
      await store().debugAddIslandItem('kai', 1);
      final id = snap().growth.id;
      var last = snap().growth.affinity;
      expect(last, 106);
      for (final item in ['hane', 'kai']) {
        await actions().useIslandItem(item, id);
        expect(snap().growth.affinity, greaterThan(last), reason: item);
        last = snap().growth.affinity;
      }
      // 時間がたっても・起動しなおしても減らない
      clock.nextDay();
      clock.nextDay();
      await relaunch();
      await walk(3000);
      expect(snap().growth.affinity, last);
      expect(snap().growth.hearts, 5);
      for (final a in [100, 106, last, 5000]) {
        expect(BondLevel.of(a), BondLevel.partner);
        expect(IslandBalance.findChance(affinity: a), closeTo(0.375, 1e-9));
      }
      // 引き継ぎでも、100 をこえた数のまま
      final moved = jsonEncode(await TransferFile.build(store().db.reader));
      expect(moved, contains('"affinity":$last'));
    });

    test('お知らせずみと受け取りずみは別。再起動しても、もう一度知らせない', () async {
      IslandBalance.debugBaseFind = 1;
      await walk(4000);
      expect(snap().islandFinds.every((f) => !f.notified), isTrue);
      await actions().markFindsNotified(
        finds: [for (final f in snap().islandFinds) (f.date, f.slot)],
      );
      await relaunch();
      await walk(4000);
      expect(snap().islandFinds.every((f) => f.notified), isTrue);
      expect(snap().islandFinds.every((f) => f.claimable), isTrue);
      expect((await actions().claimIslandFinds()).isEmpty, isFalse);
    });

    test('DB 版 10 → 11：前の発見・未受け取り・持ち物はそのまま。お知らせは出さない', () async {
      IslandBalance.debugBaseFind = 1;
      await walk(6000);
      await store().debugUnlockArea('forest');
      await store().debugAddIslandItem('happa', 2);
      await store().debugSetAffinity(100);
      final before = snap();
      await closeDbContainer(c);
      final raw = await testDbFactory.openDatabase(loc.gameDbPath);
      for (final (t, col) in [
        ('pets', 'bond_max'),
        ('island_finds', 'found'),
        ('island_finds', 'notified'),
        ('island_areas', 'notified'),
      ]) {
        await raw.execute('ALTER TABLE $t DROP COLUMN $col');
      }
      await dropGameV12(raw);
      await raw.execute('PRAGMA user_version = 10');
      await raw.close();
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
      final now = snap();
      expect(now.islandFinds.map(sig), before.islandFinds.map(sig));
      expect(now.islandFinds.every((f) => f.notified && f.claimable), isTrue);
      expect(now.islandItems, before.islandItems);
      expect(now.island.unannounced, isEmpty);
      expect(now.growth.affinity, 100);
      await walk(6000);
      expect(
        snap().growth.bondMaxPending,
        isTrue,
        reason: 'もう最大の子も、演出は 1 回見られる',
      );
      final total = before.islandFinds.fold(0, (n, f) => n + f.count);
      final claim = await actions().claimIslandFinds();
      expect(claim.items.values.fold(0, (a, b) => a + b), total);
    });
  });
}
