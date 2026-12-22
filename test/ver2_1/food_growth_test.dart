// Ver.2.1：ごはんで少し育つ（報告書 171 §3、ご確認ずみの数値）。
// - きのみ 100・にんじん 200・おさかな 300。だいすき ×1.2・にがて ×0.8
// - 1 匹 1 日 500 まで。超える分は 0（ごはんとしては食べる）
// - たまご・おなかいっぱい（90 以上）・断られたとき・？の木の実では育たない
// - 歩数の台帳・連続記録・おみやげ・島の探索・合計歩数は、ごはんでは増えない
// - 食材・育成エネルギー・その日の量を 1 つのトランザクションで書く
// - DB 版 12 → 13：前のデータは変わらず、新しい列は 0
// - 引き継ぎファイルには、その日の量を書かない（復元した日は数えなおしになる）
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/db_schema.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/db/transfer_file.dart';
import 'package:walk_pet/data/models/food.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/pets/appetite.dart';
import 'package:walk_pet/domain/pets/food_growth.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

final _t0 = DateTime(2026, 12, 21, 12);

void main() {
  group('計算（純粋な関数）', () {
    test('食材ごとの量と好みの倍率', () {
      expect(findFoodById('kinomi')!.growthValue, 100);
      expect(findFoodById('ninjin')!.growthValue, 200);
      expect(findFoodById('osakana')!.growthValue, 300);
      expect(findFoodById('mystery_berry')!.growthValue, 0);
      // さんぽどり：きのみ だいすき・にんじん にがて
      expect(FoodGrowth.gain('sanpodori', 'kinomi'), 120);
      expect(FoodGrowth.gain('sanpodori', 'ninjin'), 160);
      expect(FoodGrowth.gain('sanpodori', 'osakana'), 300);
      // あしぽ：おさかな だいすき・きのみ にがて
      expect(FoodGrowth.gain('ashipo', 'osakana'), 360);
      expect(FoodGrowth.gain('ashipo', 'kinomi'), 80);
      expect(FoodGrowth.gain('sanpodori', 'mystery_berry'), 0);
      expect(FoodGrowth.dailyCap, 500);
    });

    test('きょうの量：日付が変われば 0。日付が戻っても 0 に戻さない', () {
      expect(FoodGrowth.usedToday(null, 0, '2026-12-21'), 0);
      expect(FoodGrowth.usedToday('2026-12-21', 300, '2026-12-21'), 300);
      expect(FoodGrowth.usedToday('2026-12-21', 300, '2026-12-22'), 0);
      expect(FoodGrowth.usedToday('2026-12-21', 300, '2026-12-20'), 300);
      expect(FoodGrowth.saveDate('2026-12-21', '2026-12-20'), '2026-12-21');
      expect(FoodGrowth.saveDate('2026-12-21', '2026-12-22'), '2026-12-22');
      expect(FoodGrowth.saveDate(null, '2026-12-22'), '2026-12-22');
    });

    test('入る量：残りが少なければ一部だけ。上限・おなかいっぱい・たまごは 0', () {
      FoodGrowthPreview p(
        String food, {
        int used = 0,
        int sat = 50,
        GrowthStage stage = GrowthStage.child,
      }) => FoodGrowth.preview(
        speciesId: 'sanpodori',
        foodId: food,
        stage: stage,
        isFree: false,
        satiety: sat,
        usedToday: used,
      );
      expect(p('osakana').amount, 300);
      expect(p('osakana', used: 400).amount, 100);
      expect(p('osakana', used: 400).block, FoodGrowthBlock.partial);
      expect(FoodGrowth.label(p('osakana', used: 400)), 'そだち +100');
      expect(p('osakana', used: 500).amount, 0);
      expect(FoodGrowth.label(p('osakana', used: 500)), 'そだち きょうは おしまい');
      expect(p('osakana', sat: 89).amount, 300);
      expect(p('osakana', sat: 90).amount, 0);
      expect(p('osakana', sat: 90).block, FoodGrowthBlock.full);
      expect(p('osakana', stage: GrowthStage.egg).amount, 0);
      expect(FoodGrowth.label(p('mystery_berry')), isNull);
    });
  });

  group('SQLite', () {
    late FakeClock clock;
    late SharedPreferences prefs;
    late StorageLocations loc;
    late ProviderContainer c;
    late FakeHealthRepository health;

    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
    PetGrowth pet(String id) =>
        store().snapshot.pets.firstWhere((p) => p.id == id);
    String partner() => store().snapshot.growth.id;
    Future<FeedResult> feed(
      String food, {
      String? petId,
      int satiety = 20,
    }) async {
      await store().debugSetSatiety(satiety, petId: petId);
      await store().debugAddFood(food);
      return c.read(gameActionsProvider).offerFood(food, petId: petId);
    }

    Future<void> relaunch() async {
      await closeDbContainer(c);
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
    }

    /// 島で暮らしていない、育てている仲間を足す
    Future<String> addFriend(
      String species,
      GrowthStage stage,
      int energy,
    ) async {
      await store().debugAddResident(species);
      final db = store().db.rawDatabase;
      final id =
          (await db.query(
                'pets',
                where: 'is_partner = 0',
                orderBy: 'rowid DESC',
                limit: 1,
              )).first['id']
              as String;
      await db.update(
        'pets',
        {
          'growth_stage': stage.name,
          'stage_seen': stage.name,
          'branch': null,
          'energy': energy,
          'free_since': null,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await relaunch();
      return id;
    }

    setUp(() async {
      clock = FakeClock(_t0)..install();
      addTearDown(clock.uninstall);
      prefs = await preparePrefs({});
      loc = await tempLocations();
      health = FakeHealthRepository(steps: 0);
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      await store().debugSetGrowth(GrowthStage.child, null);
    });

    test('相棒：1 日 500 まで。超える分は 0 でも、なかよし度・満腹度・食材は今までどおり', () async {
      final id = partner();
      final e0 = pet(id).energy;
      final r1 = await feed('osakana');
      expect(r1.ok, isTrue);
      expect(r1.growth, 300);
      expect(pet(id).energy, e0 + 300);
      expect(pet(id).foodGrowthToday, 300);
      // 残り 200：おさかな（300）でも 200 だけ
      final r2 = await feed('osakana');
      expect(r2.growth, 200);
      expect(pet(id).energy, e0 + 500);
      expect(pet(id).foodGrowthToday, 500);
      // 上限のあと：食べる。なかよし度は増え、食材は減り、育たない
      final a = pet(id).affinity;
      final r3 = await feed('kinomi');
      expect(r3.ok, isTrue);
      expect(r3.growth, 0);
      expect(pet(id).energy, e0 + 500);
      expect(pet(id).affinity, greaterThan(a));
      expect(store().snapshot.inventory, isEmpty);
    });

    test('相棒以外の仲間も育つ。相棒には入らない', () async {
      final p = partner();
      final f = await addFriend('ashipo', GrowthStage.child, 10000);
      final e0 = pet(p).energy;
      final r = await feed('osakana', petId: f); // あしぽ：おさかな だいすき
      expect(r.growth, 360);
      expect(pet(f).energy, 10360);
      expect(pet(f).foodGrowthToday, 360);
      expect(pet(p).energy, e0);
      expect(pet(p).foodGrowthToday, 0);
    });

    test('歩数の台帳・連続記録・島の探索・おみやげは、ごはんでは増えない', () async {
      final db = store().db.rawDatabase;
      Future<List<Map<String, Object?>>> q(String sql) => db.rawQuery(sql);
      final grants = await q(
        'SELECT * FROM ${DbSchema.healthAlias}.energy_grants',
      );
      final days = await q('SELECT * FROM ${DbSchema.healthAlias}.step_days');
      final meta = await q('SELECT island_points, max_seen_date FROM meta');
      final streak = await q('SELECT * FROM streak');
      final souvenirs = await q('SELECT * FROM grants');
      for (final f in ['osakana', 'ninjin', 'kinomi']) {
        expect((await feed(f)).ok, isTrue);
      }
      expect(pet(partner()).foodGrowthToday, greaterThan(0));
      expect(
        await q('SELECT * FROM ${DbSchema.healthAlias}.energy_grants'),
        grants,
      );
      expect(await q('SELECT * FROM ${DbSchema.healthAlias}.step_days'), days);
      expect(await q('SELECT island_points, max_seen_date FROM meta'), meta);
      expect(await q('SELECT * FROM streak'), streak);
      expect(await q('SELECT * FROM grants'), souvenirs);
    });

    test('たまご・おなかいっぱい・？の木の実では育たない', () async {
      final id = partner();
      final e0 = pet(id).energy;
      expect((await feed('osakana', satiety: 95)).growth, 0);
      expect((await feed('mystery_berry')).growth, 0);
      expect(pet(id).energy, e0);
      expect(pet(id).foodGrowthToday, 0);
      await store().debugSetGrowth(GrowthStage.egg, null);
      final egg = pet(id).energy;
      // たまごは食べない（報告書 174）：食材も減らない。お世話は egg_care_test
      final had = store().snapshot.inventory.length;
      final r = await feed('osakana');
      expect(r.ok, isFalse);
      expect(r.growth, 0);
      expect(pet(id).energy, egg);
      expect(store().snapshot.inventory.length, had + 1);
    });

    test('日付が変われば、また 500 まで。端末の日付を戻しても、数えなおさない', () async {
      final id = partner();
      await feed('osakana');
      await feed('osakana');
      expect(pet(id).foodGrowthToday, 500);
      clock.advance(const Duration(days: 1));
      await relaunch();
      expect(pet(id).foodGrowthToday, 0);
      expect((await feed('osakana')).growth, 300);
      // 前の日へ戻す：きょうの分（300）が残っていて、あと 200 まで
      clock.advance(const Duration(days: -1));
      await relaunch();
      expect(pet(id).foodGrowthToday, 300);
      expect((await feed('osakana')).growth, 200);
      expect((await feed('osakana')).growth, 0);
      // 進めて戻しても、日付は前に戻らない（新しい日にもう一度 500）
      clock.advance(const Duration(days: 1));
      await relaunch();
      expect(pet(id).foodGrowthToday, 500);
      clock.advance(const Duration(days: 1));
      await relaunch();
      expect(pet(id).foodGrowthToday, 0);
    });

    test('ごはんで段階に届いたら進む。演出（stageSeen）はまだ＝今までの進化の演出が出る', () async {
      final cfg = GrowthConfig.of('ashipo');
      final f = await addFriend(
        'ashipo',
        GrowthStage.baby,
        cfg.threshold(GrowthStage.child) - 50,
      );
      final r = await feed('kinomi', petId: f);
      expect(r.growth, 80);
      expect(r.evolved, isTrue);
      expect(pet(f).stage, GrowthStage.child);
      expect(pet(f).stageSeen, GrowthStage.baby);
    });

    test('途中で落ちたら、食材・育成エネルギー・その日の量は、すべて元のまま', () async {
      final id = partner();
      final e0 = pet(id).energy;
      await store().debugSetSatiety(20);
      await store().debugAddFood('osakana');
      GameDatabase.debugCrashAt = 'feed:pet';
      await expectLater(
        store().feed('osakana'),
        throwsA(isA<SimulatedCrash>()),
      );
      GameDatabase.debugCrashAt = null;
      await relaunch();
      expect(pet(id).energy, e0);
      expect(pet(id).foodGrowthToday, 0);
      expect(store().snapshot.inventory.single.count, 1);
    });

    test('DB 版 12 → いまの版：前のデータは変わらず、新しい列は 0。そのまま育つ', () async {
      final id = partner();
      final db = store().db.rawDatabase;
      await db.update(
        'pets',
        {'energy': 12345, 'affinity': 21},
        where: 'id = ?',
        whereArgs: [id],
      );
      await dropGameV13(db);
      await db.execute('PRAGMA main.user_version = 12');
      await relaunch();
      final v = await store().db.rawDatabase.rawQuery(
        'PRAGMA main.user_version',
      );
      expect(v.first.values.first, DbSchema.gameVersion);
      final row = (await store().db.rawDatabase.query(
        'pets',
        where: 'id = ?',
        whereArgs: [id],
      )).first;
      expect(row['food_growth_date'], isNull);
      expect(row['food_growth_today'], 0);
      expect(row['energy'], 12345);
      expect(row['affinity'], 21);
      expect((await feed('osakana')).growth, 300);
      expect(pet(id).energy, 12645);
    });

    test('引き継ぎファイルには、その日の量を書かない（育った分は育成エネルギーに入る）', () async {
      await feed('osakana');
      final d = (await store().db.read(TransferFile.build)).value!;
      for (final p in (d['pets'] as List).cast<Map>()) {
        expect(p.keys, isNot(contains('food_growth_date')));
        expect(p.keys, isNot(contains('food_growth_today')));
      }
    });
  });
}
