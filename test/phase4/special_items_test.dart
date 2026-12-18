// Phase 4d：特殊アイテム・ブースト（報告書 86）。
// 実際の歩数・健康データは変えず、ゲームの中の育成エネルギー・探索ポイント・これから作る探索の結果にだけ効くこと。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/items/special_items.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  group('決まり（純粋な関数）', () {
    test('6 種類。ID は重ならない。歩数・回数の物は量が 1 以上', () {
      expect(SpecialItems.all.map((i) => i.id).toSet(), {
        'boost_shoes',
        'magic_compass',
        'lucky_clover',
        'friendship_berry',
        'souvenir_bag',
        'dream_bell',
      });
      for (final i in SpecialItems.all) {
        if (!i.effect.instant) expect(i.amount, greaterThan(0), reason: i.id);
      }
    });

    test('追加分は累計で計算：少しずつでも、まとめてでも同じ合計', () {
      var used = 0;
      var extra = 0;
      for (final s in [333, 333, 334, 1000, 1000]) {
        extra += SpecialItems.extraFor(used, s, 150);
        used += s;
      }
      expect(extra, SpecialItems.extraFor(0, 3000, 150));
      expect(extra, 1500);
      expect(SpecialItems.extraFor(0, 3000, 200), 3000);
      expect(SpecialItems.extraFor(0, 3000, 100), 0);
    });
  });

  group('SQLite', () {
    late FakeClock clock;
    late FakeHealthRepository health;
    late SharedPreferences prefs;
    late StorageLocations loc;
    late ProviderContainer c;

    GameStore store() => c.read(gameStoreProvider);
    GameSnapshot snap() => store().snapshot;
    PetGrowth pet(String id) => snap().pets.firstWhere((p) => p.id == id);
    String partner() => snap().growth.id;
    Future<void> sync() => c.read(gameActionsProvider).sync(SyncReason.launch);
    Future<ItemUseResult> use(String id) =>
        c.read(gameActionsProvider).useSpecialItem(id);
    ActiveBoost? boost(String itemId) =>
        snap().boosts.where((b) => b.itemId == itemId).firstOrNull;

    Future<void> launch([bool fresh = false]) async {
      if (fresh) {
        prefs = await preparePrefs({});
        loc = await tempLocations();
      } else {
        await closeDbContainer(c);
      }
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    /// 今日の歩数を [steps] にして同期する
    Future<void> walk(int steps) async {
      health.setSuccess(steps);
      await sync();
    }

    setUp(() async {
      // 保存・受け取りの決まりを見るテスト：素材は必ず見つかることにする（Phase 6-3a）
      IslandBalance.debugBaseFind = 1;
      addTearDown(() => IslandBalance.debugBaseFind = null);
      clock = FakeClock(DateTime(2026, 12, 11, 9))..install();
      addTearDown(clock.uninstall);
      health = FakeHealthRepository(steps: 0);
      await launch(true);
      await sync();
    });

    test('てくてくシューズ：使った後の 3,000 歩だけ 2 倍。使う前の歩数・残りを超えた歩数には効かない', () async {
      final id = partner();
      await walk(5000);
      final e0 = pet(id).energy;
      final p0 = snap().island.points;
      await store().debugAddSpecialItem('boost_shoes', 1);
      // Phase 4f：5,000 歩でたまごがかえり「はじめての ふ化」でシューズを 1 つもらっているので、
      // 個数は「使う前から 1 つ減る」で確かめる（4d では 0 になるのを確かめていた）
      final n0 = snap().specialItems['boost_shoes'] ?? 0;
      final r = await use('boost_shoes');
      expect(r.status, ItemUseStatus.used);
      expect(r.startsTomorrow, isFalse);
      expect(pet(id).energy, e0, reason: '使う前の 5,000 歩には効かない');
      expect(
        snap().specialItems['boost_shoes'] ?? 0,
        n0 - 1,
        reason: '1 つ減る',
      );

      await walk(6000); // +1,000 歩 → +1,000 ＋ 追加 1,000
      expect(pet(id).energy, e0 + 2000);
      expect(boost('boost_shoes')!.remaining, 2000);
      await walk(9000); // +3,000 歩 → 追加は残りの 2,000 だけ
      expect(pet(id).energy, e0 + 2000 + 3000 + 2000);
      expect(boost('boost_shoes')!.ended, isTrue);
      await walk(10000);
      expect(pet(id).energy, e0 + 2000 + 5000 + 1000, reason: '終わった後は追加なし');
      expect(
        snap().island.points,
        p0 + 5000,
        reason: '探索ポイントは歩いた分だけ（シューズは育成エネルギーだけ）',
      );
    });

    test('同期のくり返し・再起動でも二重にならない（使用中の状態も残る）', () async {
      final id = partner();
      await walk(1000);
      final e0 = pet(id).energy;
      await store().debugAddSpecialItem('boost_shoes', 1);
      await use('boost_shoes');
      await walk(2000);
      await sync();
      await sync();
      await launch();
      await sync();
      expect(pet(id).energy, e0 + 2000);
      expect(boost('boost_shoes')!.used, 1000);
      expect(boost('boost_shoes')!.ended, isFalse);
    });

    test('使う直前に歩数を確認できない → あしたの歩数から（今日の分は届いても効かない）', () async {
      final id = partner();
      await walk(1000);
      await store().debugAddSpecialItem('boost_shoes', 1);
      health.setFailure();
      final r = await use('boost_shoes');
      expect(r.status, ItemUseStatus.used);
      expect(r.startsTomorrow, isTrue);
      final e0 = pet(id).energy;
      await walk(4000); // 今日の分があとから届いた（使う前に歩いたかもしれない）
      expect(pet(id).energy, e0 + 3000, reason: '今日の分には効かない');
      expect(boost('boost_shoes')!.used, 0);
      clock.nextDay();
      await store().reload();
      await walk(1000);
      expect(pet(id).energy, e0 + 3000 + 2000, reason: 'あしたの分から効く');
    });

    test('前の日の歩数があとから届いても効かない（使った日より前）', () async {
      final id = partner();
      await walk(1000);
      clock.nextDay();
      await store().reload();
      health.history['2026-12-11'] = 1000;
      await walk(0);
      await store().debugAddSpecialItem('boost_shoes', 1);
      await use('boost_shoes');
      final e0 = pet(id).energy;
      // 昨日の歩数が遅れて増えていた（取り直しで +3,000）
      health.history['2026-12-11'] = 4000;
      await walk(0);
      expect(pet(id).energy - e0, anyOf(0, 3000), reason: '取り直しの有無に関係なく追加はない');
      expect(boost('boost_shoes')!.used, 0);
    });

    test('パートナーを替えると止まり、別のペットには効かない。戻すとまた進む', () async {
      final a = partner();
      await store().debugAddSpecialItem('boost_shoes', 1);
      await use('boost_shoes');
      await store().debugAddResident('ashipo');
      final b = snap().pets.firstWhere((p) => p.id != a).id;
      await c.read(gameActionsProvider).setPartner(b);
      final eb = pet(b).energy;
      await walk(2000);
      expect(pet(b).energy, eb + 2000, reason: 'B には追加なし');
      expect(boost('boost_shoes')!.used, 0);
      expect(boost('boost_shoes')!.petId, a);
      await c.read(gameActionsProvider).setPartner(a);
      final ea = pet(a).energy;
      await walk(3000);
      expect(pet(a).energy, ea + 2000);
    });

    test('同じ種類は重ねて使えない（数は減らない）。ちがう種類はいっしょに使える', () async {
      await store().debugAddSpecialItem('boost_shoes', 2);
      await store().debugAddSpecialItem('magic_compass', 1);
      expect((await use('boost_shoes')).status, ItemUseStatus.used);
      expect((await use('boost_shoes')).status, ItemUseStatus.alreadyActive);
      expect(snap().specialItems['boost_shoes'], 1);
      expect((await use('magic_compass')).status, ItemUseStatus.used);
      final p0 = snap().island.points;
      final e0 = snap().growth.energy;
      await walk(2000);
      expect(snap().growth.energy, e0 + 4000);
      expect(snap().island.points, p0 + 3000);
    });

    test('ふしぎなコンパス：探索ポイントだけ 1.5 倍（3,000 歩ぶん）。育成エネルギーは変わらない', () async {
      await walk(2000);
      await store().debugAddSpecialItem('magic_compass', 1);
      await use('magic_compass');
      final p0 = snap().island.points;
      final e0 = snap().growth.energy;
      await walk(7000);
      expect(snap().island.points, p0 + 5000 + 1500);
      expect(snap().growth.energy, e0 + 5000);
      expect(boost('magic_compass')!.ended, isTrue);
    });

    test('おみやげバッグ：これから作る探索の回だけ +1。作った回は変えない', () async {
      await store().debugSetGrowth(GrowthStage.adult, 'genki');
      await walk(2000);
      final before = snap().islandFinds.single;
      await store().debugAddSpecialItem('souvenir_bag', 1);
      await use('souvenir_bag');
      await walk(4000);
      final finds = snap().islandFinds;
      expect(finds, hasLength(2));
      final first = finds.firstWhere((f) => f.slot == 0);
      expect(first.count, before.count, reason: '確定した結果は変わらない');
      expect(first.boost, isNull);
      final second = finds.firstWhere((f) => f.slot == 1);
      expect(second.boost, 'souvenir_bag');
      expect(second.count, greaterThanOrEqualTo(2));
      expect(boost('souvenir_bag')!.ended, isTrue);
      await walk(6000);
      expect(snap().islandFinds.firstWhere((f) => f.slot == 2).boost, isNull);
    });

    test('しあわせのクローバー：次の 3 回だけ。探索の回数は増えない', () async {
      await store().debugSetGrowth(GrowthStage.adult, 'genki');
      await store().debugAddSpecialItem('lucky_clover', 1);
      await use('lucky_clover');
      await walk(10000);
      final finds = snap().islandFinds;
      expect(finds, hasLength(5), reason: '回数は歩数だけで決まる');
      expect(
        finds.where((f) => f.boost == 'lucky_clover').map((f) => f.slot),
        unorderedEquals([0, 1, 2]),
      );
      expect(boost('lucky_clover')!.ended, isTrue);
    });

    test('なかよしの実：なかよし度 +10。ゆめの鈴：ゆめのすがたのときだけ 1 日のびる', () async {
      final a0 = snap().growth.affinity;
      await store().debugAddSpecialItem('friendship_berry', 1);
      expect((await use('friendship_berry')).gained, 10);
      expect(snap().growth.affinity, a0 + 10);

      await store().debugAddSpecialItem('dream_bell', 1);
      expect((await use('dream_bell')).status, ItemUseStatus.notApplicable);
      expect(snap().specialItems['dream_bell'], 1, reason: '使えなければ減らない');
      await store().debugSetForm(PetForm.values.last);
      final until = DateTime.parse(snap().pet.formUntilDate!);
      expect((await use('dream_bell')).status, ItemUseStatus.used);
      expect(
        DateTime.parse(snap().pet.formUntilDate!),
        until.add(const Duration(days: 1)),
      );
    });

    test('使い終わったら 1 回だけ知らせる（知らせた後は一覧から消える）', () async {
      await store().debugAddSpecialItem('magic_compass', 1);
      await use('magic_compass');
      await walk(5000);
      expect(boost('magic_compass')!.ended, isTrue);
      await c.read(gameActionsProvider).markBoostEndsSeen();
      expect(boost('magic_compass'), isNull);
      await launch();
      expect(boost('magic_compass'), isNull);
    });

    test('追加分は別の記録に残り、実際に歩いた記録（健康データ用 DB）は変えない', () async {
      await store().debugAddSpecialItem('boost_shoes', 1);
      await use('boost_shoes');
      await walk(1500);
      final db = (store() as DbGameStore).db.reader;
      final measured =
          (await db.rawQuery(
                "SELECT SUM(amount) AS n FROM health.energy_grants WHERE source = 'measured'",
              )).first['n']
              as int;
      expect(measured, 1500);
      final extra = await db.query('boost_grants');
      expect(extra.single['base'], 1500);
      expect(extra.single['extra'], 1500);
      expect(extra.single['target'], 'energy');
    });
  });
}
