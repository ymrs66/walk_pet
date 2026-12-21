// Phase 3-2〜3-4：探索の結果の保存・受け取り、探索素材の使い道、住人とのふれあい（SQLite）。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/gift_taste.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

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

  GameStore store() => c.read(gameStoreProvider);
  GameSnapshot snap() => store().snapshot;
  List<IslandFindRecord> finds() => snap().islandFinds;
  Future<HomeSyncResult> sync() =>
      c.read(gameActionsProvider).sync(SyncReason.launch);

  Future<void> launch([Map<String, Object>? values]) async {
    if (values != null) {
      prefs = await preparePrefs(values);
      loc = await tempLocations();
    } else {
      await closeDbContainer(c);
    }
    c = await createDbContainer(prefs: prefs, health: health, locations: loc);
    c.listen(stepProvider, (_, _) {});
  }

  /// 新しく始めた利用者。たまごは探索に出ないので、ベビーにしておく
  Future<void> start() async {
    await launch({});
    await store().debugSetGrowth(GrowthStage.baby, null);
  }

  String sig(IslandFindRecord f) =>
      '${f.date}#${f.slot} ${f.petId} ${f.areaId} ${f.materialId} '
      '${f.count} ${f.eventKind} ${f.story}';

  setUp(() async {
    // 保存・受け取りの決まりを見るテスト：素材は必ず見つかることにする（Phase 6-3a）
    IslandBalance.debugBaseFind = 1;
    addTearDown(() => IslandBalance.debugBaseFind = null);
    clock = FakeClock(DateTime(2026, 12, 9, 9))..install();
    addTearDown(clock.uninstall);
    health = FakeHealthRepository(steps: 0);
  });

  group('探索の結果の保存（3-2）', () {
    test('2,000 歩ごとに 1 回・1 日 5 回まで。受け取るまで素材は増えない。同期・再起動で増えない', () async {
      await start();
      health.setSuccess(7000);
      await sync();
      expect(finds(), hasLength(3));
      expect(finds().every((f) => !f.claimed), isTrue);
      expect(snap().islandItems, isEmpty);
      await sync();
      await launch();
      await sync();
      expect(finds(), hasLength(3), reason: '同じ回は作り直さない');
      health.setSuccess(30000);
      await sync();
      expect(finds(), hasLength(5), reason: '1 日 5 回まで');
      for (final f in finds()) {
        expect(f.story, contains(f.petName));
        expect(f.story, contains(IslandCatalog.area(f.areaId).name));
      }
    });

    test('たまごだけなら探索しない。かえったら、その日の届いた回を作る（0 回で締めない）', () async {
      await launch({});
      health.setSuccess(4000);
      await sync();
      expect(finds(), isEmpty, reason: 'たまごは探索に出ない');
      await store().debugSetGrowth(GrowthStage.baby, null);
      await sync();
      expect(finds(), hasLength(2));
    });

    test('取得の失敗を 0 歩として扱わない：あとで取れたら、その回を作る', () async {
      await start();
      health.setFailure();
      await sync();
      expect(finds(), isEmpty);
      health.setSuccess(4000);
      await sync();
      expect(finds(), hasLength(2));
    });

    test('同じ日に歩数が増えた：新しく届いた回だけ足し、決まった回は変えない', () async {
      await start();
      health.setSuccess(4000);
      await sync();
      final before = finds().map(sig).toList();
      expect(before, hasLength(2));
      // 住人が増え、エリアも開いたあとで、続きを歩く
      await store().debugAddResident('arukinoko');
      await store().debugUnlockArea(null);
      clock.advance(const Duration(hours: 5));
      health.setSuccess(9000);
      await sync();
      expect(finds(), hasLength(4));
      expect(
        finds().take(2).map(sig),
        before,
        reason: '担当・エリア・素材・できごとは変わらない',
      );
    });

    test('開かなかった日・遅れて届いた前の日の歩数では作らない（Phase 6-5）', () async {
      await start();
      clock.setTo(DateTime(2026, 12, 17, 9));
      health.history['2026-12-09'] = 10000;
      health.history['2026-12-16'] = 10000;
      health.setSuccess(0);
      await sync();
      expect(finds(), isEmpty);
    });

    test('時刻が前に戻っても、同じ日の回を二重に作らない', () async {
      await start();
      health.setSuccess(6000);
      await sync();
      clock.nextDay();
      health.setSuccess(2000);
      await sync();
      expect(finds(), hasLength(4));
      // タイムゾーンの変更などで、日付が前の日に戻る
      clock.setTo(DateTime(2026, 12, 9, 23));
      health.setSuccess(9000);
      await sync();
      expect(finds(), hasLength(4));
    });
  });

  group('受け取り（3-2）', () {
    test('まとめて受け取る：素材が増え、図鑑に登録。2 回目は何もない', () async {
      await start();
      health.setSuccess(10000);
      await sync();
      final total = finds().fold(0, (n, f) => n + f.count);
      final claim = await c.read(gameActionsProvider).claimIslandFinds();
      expect(claim.items.values.fold(0, (n, v) => n + v), total);
      expect(claim.newMaterials, isNotEmpty);
      expect(snap().islandItems.values.fold(0, (n, v) => n + v), total);
      for (final id in snap().islandItems.keys) {
        expect(snap().discoveries, contains(IslandCatalog.discoveryKey(id)));
      }
      expect(finds().every((f) => f.claimed), isTrue, reason: 'できごとは残る');
      final again = await c.read(gameActionsProvider).claimIslandFinds();
      expect(again.isEmpty, isTrue);
      await launch();
      expect(snap().islandItems.values.fold(0, (n, v) => n + v), total);
    });

    test('連打しても二重にならない', () async {
      await start();
      health.setSuccess(10000);
      await sync();
      final total = finds().fold(0, (n, f) => n + f.count);
      final a = c.read(gameActionsProvider);
      final r = await Future.wait([
        a.claimIslandFinds(),
        a.claimIslandFinds(),
        a.claimIslandFinds(),
      ]);
      expect(r.where((x) => !x.isEmpty), hasLength(1));
      expect(snap().islandItems.values.fold(0, (n, v) => n + v), total);
    });

    test('受け取る前に閉じても、できごとは消えない（あとで受け取れる）', () async {
      await start();
      health.setSuccess(6000);
      await sync();
      await launch();
      expect(finds().where((f) => !f.claimed), hasLength(3));
      clock.setTo(DateTime(2026, 12, 25, 9));
      health.setSuccess(0);
      await launch();
      expect(
        finds().where((f) => !f.claimed),
        hasLength(3),
        reason: '7 日を過ぎても、受け取っていない分は表示する',
      );
      final claim = await c.read(gameActionsProvider).claimIslandFinds();
      expect(claim.isEmpty, isFalse);
    });

    test('健康データを消しても素材・図鑑・できごとは残り、同じ回を二重に作らない', () async {
      await start();
      health.setSuccess(8000);
      await sync();
      await c.read(gameActionsProvider).claimIslandFinds();
      final items = Map.of(snap().islandItems);
      await store().eraseHealthData();
      health.setSuccess(8000);
      await sync();
      expect(finds(), hasLength(4));
      expect(finds().every((f) => f.claimed), isTrue);
      expect(snap().islandItems, items);
    });

    test('データのリセットで、できごと・素材も最初に戻る', () async {
      await start();
      health.setSuccess(8000);
      await sync();
      await c.read(gameActionsProvider).claimIslandFinds();
      await store().resetGameData();
      expect(finds(), isEmpty);
      expect(snap().islandItems, isEmpty);
    });
  });

  group('素材の使い道（3-3）・ふれあい（3-4）', () {
    test('たべもの：パートナー・育てている子と食べる。島で自由に暮らす子には使えない（Ver.2.1）', () async {
      await start();
      await store().debugAddIslandItem('kinomi_s', 3);
      await store().debugAddResident('ashipo');
      await store().debugAddResident('arukinoko');
      final partner = snap().pets.first;
      final raising = snap().pets.firstWhere((p) => p.speciesId == 'ashipo');
      final free = snap().pets.firstWhere((p) => p.speciesId == 'arukinoko');
      // 島で自由に暮らす子にする
      await (store() as DbGameStore).db.rawDatabase.update(
        'pets',
        {'free_since': '2026-12-01T00:00:00.000Z'},
        where: 'id = ?',
        whereArgs: [free.id],
      );
      await store().reload();
      final a = c.read(gameActionsProvider);
      expect(await a.useIslandItem('kinomi_s', free.id), isNull);
      expect(await a.useIslandItem('kinomi_s', 'no_such_pet'), isNull);
      expect(snap().islandItems['kinomi_s'], 3, reason: '使えなければ減らない');
      final r = await a.useIslandItem('kinomi_s', partner.id);
      expect(r!.gained, 2);
      expect(snap().pets.first.affinity, partner.affinity + 2);
      final r2 = await a.useIslandItem('kinomi_s', raising.id);
      expect(r2!.gained, 2);
      expect(
        snap().pets.firstWhere((p) => p.id == raising.id).affinity,
        raising.affinity + 2,
      );
      expect(snap().pets.first.affinity, partner.affinity + 2, reason: 'ほかの子は変わらない');
      expect(snap().islandItems['kinomi_s'], 1);
    });

    test('おくりもの：だれにでも。相手の好みで増え方が変わる（Phase 6-3b）。なかよし度は下がらない', () async {
      await start();
      await store().debugAddResident('arukinoko');
      await store().debugAddIslandItem('happa', 1);
      await store().debugAddIslandItem('hane', 1);
      final kinoko = snap().pets.firstWhere((p) => p.speciesId == 'arukinoko');
      final a = c.read(gameActionsProvider);
      final liked = await a.useIslandItem('happa', kinoko.id);
      expect(liked!.taste, GiftTaste.love, reason: 'あるきのこは はっぱが大好き');
      expect(liked.gained, 6);
      expect(liked.firstTime, isTrue);
      final plain = await a.useIslandItem('hane', kinoko.id);
      expect(plain!.taste == GiftTaste.love, isFalse);
      expect(plain.gained, 2);
      expect(await a.useIslandItem('hane', kinoko.id), isNull, reason: 'もうない');
      expect(
        snap().pets.firstWhere((p) => p.id == kinoko.id).affinity,
        kinoko.affinity + 8,
      );
    });

    test('コレクションは使えない（なくならない）', () async {
      await start();
      await store().debugAddIslandItem('tane', 1);
      expect(
        await c
            .read(gameActionsProvider)
            .useIslandItem('tane', snap().pets.first.id),
        isNull,
      );
      expect(snap().islandItems['tane'], 1);
    });

    test('住人をなでる：1 日 3 回まで、なかよし度 +1', () async {
      await start();
      await store().debugAddResident('sanpodori');
      final r = snap().pets.firstWhere((p) => !p.isPartner);
      final a = c.read(gameActionsProvider);
      for (var i = 0; i < 3; i++) {
        expect(await a.touchResident(r.id), isTrue);
      }
      expect(await a.touchResident(r.id), isFalse);
      expect(
        snap().pets.firstWhere((p) => p.id == r.id).affinity,
        r.affinity + 3,
      );
    });
  });

  group('開発用', () {
    test('複数日の結果を作る（健康データには書かない）・交流を必ず起こす', () async {
      await start();
      await store().debugAddResident('ashipo');
      await store().debugAddResident('arukinoko');
      await store().debugUnlockArea(null);
      final made = await store().debugExploreDays(3, 10000, events: true);
      expect(made, 15);
      expect(finds().map((f) => f.date).toSet(), hasLength(3));
      expect(finds().every((f) => f.eventKind != null), isTrue);
      expect(
        finds().map((f) => f.areaId).toSet().length,
        greaterThan(1),
        reason: '今のエリアを使う',
      );
      expect(
        health.history.values.where((v) => v > 0),
        isEmpty,
        reason: 'ヘルスケアには何も書かない',
      );
      expect(
        (await store().stepDays('2026-12-01', '2026-12-31')).where(
          (d) => (d.steps ?? 0) > 0,
        ),
        isEmpty,
        reason: '日ごとの歩数の記録にも書かない',
      );
      await store().debugClearIslandFinds();
      expect(finds(), isEmpty);
    });
  });
}
