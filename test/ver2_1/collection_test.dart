// Ver.2.1：ゆめのちから・たからもの・きねんひん（報告書 178・180）の計算と保存。
//
// - 続けて 15 回以内・はじめては 5 回以内に必ず見つかる（変身をまたいでも、ペットが何匹でも）
// - 素材・特別な発見があった回、その日にもう見つけたあとの回では減らない
// - 対象の時間（変身中に歩いた分）・相棒の交代・期限切れ・取得の失敗・時刻の後戻り・途中終了
// - 歩数の報酬（育ち・探索ポイント・おみやげ・連続記録）は、変身していないときと同じ
// - きねんひん・前からの人への登録・版 12〜14 からの更新・機種変更
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/db/transfer_file.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/achievements/achievements.dart';
import 'package:walk_pet/domain/collection/collection.dart';
import 'package:walk_pet/domain/island/find_notice.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  group('一覧', () {
    test('たからもの 9 種（姿ごとに 3 つ）・きねんひん 6 種。ID・名前・画像名が重ならない', () {
      expect(Collection.treasures, hasLength(9));
      expect(Collection.keepsakes, hasLength(6));
      for (final f in DreamForm.all) {
        expect(Collection.treasuresOf(f.id), hasLength(3));
      }
      final all = Collection.all;
      expect({for (final i in all) i.key}, hasLength(15));
      expect({for (final i in all) i.asset}, hasLength(15));
      // 島の素材・どうぐと同じ名前を使わない
      final names = {for (final m in IslandCatalog.materials) m.name};
      expect(all.where((i) => names.contains(i.name)), isEmpty);
      expect(
        Collection.treasure('moon_flower')!.asset,
        'assets/items_final/treasure__fairy__moon_flower.webp',
      );
      expect(
        Collection.byKey('keepsake:first_eggshell')!.asset,
        'assets/items_final/keepsake__first_eggshell.webp',
      );
    });

    test('きねんひんの条件は、いまある目標', () {
      for (final k in Collection.keepsakes) {
        expect(Achievements.byId(k.achievement!), isNotNull, reason: k.id);
      }
    });

    test('ヒント：変身したことのない姿・まだ見ていない場所の名前を書かない', () {
      for (final i in Collection.treasures) {
        final name = Collection.formOf(i)!.name;
        expect(Collection.hintOf(i, formFound: false), isNot(contains(name)));
        expect(Collection.hintOf(i, formFound: true), contains(name));
      }
      for (final i in Collection.keepsakes) {
        final hint = Collection.hintOf(i, formFound: false);
        for (final a in IslandCatalog.areas) {
          expect(hint, isNot(contains(a.name)));
        }
      }
    });
  });

  group('抽選の計算', () {
    ({int longest, int first, double rate}) play(int seed, {int pets = 1}) {
      final r = Random(seed);
      final miss = List.filled(pets, 0), left = List.filled(pets, 0);
      final run = List.filled(pets, 0);
      final form = List.filled(pets, 'fairy');
      var longest = 0, first = 0, tries = 0, hits = 0;
      final owned = <String>{};
      for (var n = 0; n < 600; n++) {
        final p = r.nextInt(pets);
        // 使い切る前に期限が切れて、つぎの変身になることもある
        if (left[p] == 0 || r.nextInt(9) == 0) {
          left[p] = DreamPower.charge;
          form[p] = DreamForm.all[r.nextInt(3)].id;
        }
        final d = DreamPower.draw(
          seed: '$seed#$n',
          form: form[p],
          left: left[p],
          miss: miss[p],
          missTotal: miss.fold(0, (a, b) => a + b),
          anyFound: owned.isNotEmpty,
          owned: owned,
        )!;
        tries++;
        run[p]++;
        expect(d.left, left[p] - 1);
        left[p] = d.left;
        miss[p] = d.miss;
        if (d.item case final i?) {
          expect(i.form, form[p], reason: 'その姿の物だけ');
          if (owned.isEmpty) first = tries;
          owned.add(i.key);
          longest = max(longest, run[p]);
          run[p] = 0;
          hits++;
        }
      }
      return (longest: longest, first: first, rate: hits / tries);
    }

    test('続けて 15 回以内・はじめては 5 回以内に必ず（変身をまたぐ・3 匹でも）', () {
      var longest = 0, first = 0;
      final rates = <double>[];
      for (var s = 0; s < 400; s++) {
        final g = play(s, pets: s.isEven ? 1 : 3);
        longest = max(longest, g.longest);
        first = max(first, g.first);
        rates.add(g.rate);
      }
      expect(longest, 15);
      expect(first, 5);
      // 15% に「必ず」の分が足されて、およそ 16%
      final mean = rates.reduce((a, b) => a + b) / rates.length;
      expect(mean, inInclusiveRange(0.15, 0.18));
    });

    test('残りがなければ抽選しない。同じ種なら同じ結果', () {
      DreamDraw? d(String seed, int left) => DreamPower.draw(
        seed: seed,
        form: 'dwarf',
        left: left,
        miss: 14,
        missTotal: 14,
        anyFound: true,
        owned: const {},
      );
      expect(d('a', 0), isNull);
      expect(d('a', 1)!.item, isNotNull, reason: '15 回目は必ず');
      expect(d('a', 1)!.item, same(d('a', 1)!.item));
    });

    test('まだの物が出やすい（7 割は必ず、残りは 3 つのどれか）', () {
      var fresh = 0;
      const n = 3000;
      for (var i = 0; i < n; i++) {
        final d = DreamPower.draw(
          seed: 'x$i',
          form: 'fairy',
          left: 1,
          miss: 14,
          missTotal: 0,
          anyFound: true,
          owned: const {'treasure:moon_flower', 'treasure:golden_leaf'},
        )!;
        if (d.item!.id == 'fairy_vial') fresh++;
      }
      expect(fresh / n, inInclusiveRange(0.76, 0.84));
    });

    test('時間の重なり', () {
      DateTime h(int n) => DateTime(2026, 12, 21, n);
      bool o(int s, int e, int? f, int? u) => DreamPower.overlaps(
        start: h(s),
        end: h(e),
        from: f == null ? null : h(f),
        until: u == null ? null : h(u),
      );
      expect(o(9, 12, 8, 20), isTrue);
      expect(o(9, 12, 8, 10), isTrue, reason: '途中で期限が切れた');
      expect(o(9, 12, 11, 20), isTrue, reason: '途中で変身した');
      expect(o(9, 12, 5, 8), isFalse, reason: 'もう数えた時間の変身');
      expect(o(9, 12, 13, 20), isFalse);
      expect(o(9, 12, null, 20), isTrue);
      expect(o(9, 12, 8, null), isFalse);
    });

    test('おみやげは、その場所のふつうの素材だけ', () {
      for (final f in DreamForm.all) {
        for (final a in IslandCatalog.areas) {
          for (var i = 0; i < 20; i++) {
            final m = DreamPower.souvenir(f.id, a.id, 's$i')!;
            expect(a.materials, contains(m.id));
            expect(m.rare, isFalse);
          }
        }
      }
    });
  });

  group('保存（SQLite）', () {
    late FakeClock clock;
    late FakeHealthRepository health;
    late SharedPreferences prefs;
    late StorageLocations loc;
    late ProviderContainer c;

    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
    GameSnapshot snap() => store().snapshot;
    GameActions a() => c.read(gameActionsProvider);
    PetGrowth partner() => snap().pets.firstWhere((p) => p.isPartner);
    Future<Map<String, Object?>> row(String id) async =>
        (await store().db.rawDatabase.query(
          'pets',
          where: 'id = ?',
          whereArgs: [id],
        )).first;
    Future<void> setRow(String id, Map<String, Object?> v) => store()
        .db
        .rawDatabase
        .update('pets', v, where: 'id = ?', whereArgs: [id]);
    Future<(int?, int?)> dream([String? id]) async {
      final r = await row(id ?? partner().id);
      return (r['dream_left'] as int?, r['dream_miss'] as int?);
    }

    Future<List<Map<String, Object?>>> findRows() => store().db.rawDatabase
        .query('island_finds', orderBy: 'local_date, slot');
    Future<int> treasures() async =>
        (await findRows()).where((r) => r['treasure_id'] != null).length;

    Future<void> open() async {
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    Future<void> relaunch() async {
      await closeDbContainer(c);
      await open();
    }

    Future<void> sync() => a().sync(SyncReason.launch);
    Future<void> walk(int steps) async {
      health.setSuccess(steps);
      await sync();
    }

    Future<void> berry([String? id]) async {
      await store().debugAddFood('mystery_berry');
      final r = await store().offerFood(
        'mystery_berry',
        petId: id ?? partner().id,
      );
      expect(r.ok, isTrue);
    }

    /// もう 1 つ見つけたことにする（「はじめては 5 回以内」の決まりを外す）
    Future<void> foundBefore() =>
        store().db.rawDatabase.insert('collectibles', {
          'item_id': 'treasure:not_in_catalog',
          'kind': 'treasure',
          'source': 'find',
          'seen': 1,
        });

    setUp(() async {
      // 何も見つからない回だけにする（抽選の対象）
      IslandBalance.debugBaseFind = 0;
      addTearDown(() => IslandBalance.debugBaseFind = null);
      clock = FakeClock(DateTime(2026, 12, 21, 9))..install();
      addTearDown(clock.uninstall);
      // 特別などうぐの回と重ならない日を使う
      for (final d in ['2026-12-21', '2026-12-22', '2026-12-23']) {
        for (var s = 0; s < 5; s++) {
          expect(IslandGift.roll(d, s), isNull, reason: '$d#$s');
        }
      }
      health = FakeHealthRepository(steps: 0);
      prefs = await preparePrefs({});
      loc = await tempLocations();
      await open();
      await store().debugSetGrowth(GrowthStage.adult, 'genki');
      await sync();
    });

    test('変身で 15 回。見つからない回だけ減る。はじめては 5 回以内に必ず。うけとると図鑑に入る', () async {
      expect(await dream(), (null, null));
      await berry();
      expect(await dream(), (15, 0));
      expect(partner().dreamLeft, 15);
      expect(partner().formUntil, isNotNull);
      clock.advance(const Duration(hours: 3));
      await walk(10000);
      final rows = await findRows();
      expect(rows, hasLength(5));
      final hit = rows.where((r) => r['treasure_id'] != null).toList();
      expect(hit, hasLength(1), reason: '5 回以内に必ず・1 日 1 つ');
      final tries = (hit.single['slot']! as int) + 1;
      expect(await dream(), (15 - tries, 0), reason: '見つけたあとの回では減らない');
      expect(hit.single['pet_id'], partner().id);
      expect(hit.single['found'], 0);
      expect(hit.single['claimed_at'], isNull);
      expect(snap().collection.where((r) => r.item.form != null), isEmpty);
      // はじめての物は、受け取るまで名前を書かない
      final item = Collection.treasure(hit.single['treasure_id']! as String)!;
      expect(hit.single['story'], isNot(contains(item.name)));
      expect(item.form, partner().form);
      // 何度読んでも・開きなおしても同じ
      final before = jsonEncode(rows);
      await sync();
      await relaunch();
      await sync();
      expect(jsonEncode(await findRows()), before);
      expect(await dream(), (15 - tries, 0));

      final claim = await a().claimIslandFinds();
      expect(claim.treasures, {item.id: 1});
      expect(claim.newTreasures, [item.id]);
      expect((await a().claimIslandFinds()).isEmpty, isTrue);
      final got = snap().collection.singleWhere((r) => r.item == item);
      expect(got.firstDate, '2026-12-21');
      expect(got.petName, partner().name);
      expect(got.areaId, hit.single['area_id']);
      expect(got.waiting, isTrue);
      await a().markCollectionSeen([item.key]);
      expect(
        snap().collection.singleWhere((r) => r.item == item).waiting,
        isFalse,
      );
    });

    test('ふつうの素材・特別などうぐが見つかった回では減らない。結果も今までと同じ', () async {
      IslandBalance.debugBaseFind = 1;
      await berry();
      await walk(10000);
      expect(await dream(), (15, 0));
      expect(await treasures(), 0);
      expect(snap().islandFinds.every((f) => f.found), isTrue);
    });

    test('続けて 15 回目は必ず。変身しなおすと 15 回にもどり、続きの回数はそのまま', () async {
      await foundBefore();
      await berry();
      await setRow(partner().id, {'dream_left': 3, 'dream_miss': 12});
      await berry();
      expect(await dream(), (15, 12), reason: '足し算しない・はずれの続きは消えない');
      await walk(6000);
      expect(await treasures(), 1, reason: '13・14・15 回目のどれかで必ず');
      expect((await dream()).$2, 0);
    });

    test('残りを使い切ったら見つからない。ごはん・ゆめの鈴で期限を延ばしても増えない', () async {
      await foundBefore();
      await berry();
      await setRow(partner().id, {'dream_left': 0, 'dream_miss': 14});
      await store().debugSetSatiety(0);
      await store().debugAddFood('ninjin');
      expect((await store().offerFood('ninjin')).ok, isTrue);
      await store().debugAddSpecialItem('dream_bell', 1);
      await a().useSpecialItem('dream_bell');
      expect(await dream(), (0, 14));
      await walk(10000);
      expect(await treasures(), 0);
      expect(await dream(), (0, 14));
    });

    test('1 日 1 つは全体で。相棒を替えると、替えた子の力を使う（前の子の分は減らない）', () async {
      await store().debugAddResident('ashipo');
      final first = partner().id;
      final second = snap().pets.firstWhere((p) => !p.isPartner).id;
      await foundBefore();
      await berry(first);
      await berry(second);
      await setRow(first, {'dream_miss': 14});
      await setRow(second, {'dream_miss': 14});
      health.setSuccess(4000);
      // 交代の前に同期する：ここまでの 2 回は、前の相棒の回
      await a().setPartner(second);
      expect(await treasures(), 1);
      expect(await dream(first), (14, 0));
      expect(await dream(second), (15, 14));
      await walk(10000);
      expect(await treasures(), 1, reason: 'きょうは もう見つけた');
      expect(await dream(second), (15, 14), reason: '上限のあとの回では減らない');
      clock.nextDay();
      await walk(2000);
      expect(await treasures(), 2);
      expect(await dream(second), (14, 0));
      expect(await dream(first), (14, 0));
      final last = (await findRows()).last;
      expect(last['pet_id'], second);
    });

    test('相棒ではない子だけが変身していても、力は使わない', () async {
      await store().debugAddResident('ashipo');
      final other = snap().pets.firstWhere((p) => !p.isPartner).id;
      await berry(other);
      await walk(10000);
      expect(await treasures(), 0);
      expect(await dream(other), (15, 0));
    });

    test('はじめての 5 回は、全員のはずれの合計で数える', () async {
      await store().debugAddResident('ashipo');
      final first = partner().id;
      final second = snap().pets.firstWhere((p) => !p.isPartner).id;
      await berry(first);
      await berry(second);
      await setRow(first, {'dream_miss': 2});
      await setRow(second, {'dream_miss': 2});
      await walk(2000);
      expect(await treasures(), 1);
    });

    test('変身中に歩いて、期限のあとに開いた：歩いた分は数える。そのあとの分は数えない', () async {
      await foundBefore();
      await berry();
      await setRow(partner().id, {'dream_miss': 14});
      // 3 日後の 9 時に切れる。その日の 8 時に開いて、切れたあとの 11 時にまた開く
      clock.setTo(DateTime(2026, 12, 24, 8));
      await sync();
      clock.setTo(DateTime(2026, 12, 24, 11));
      await walk(2000);
      expect(partner().form, 'normal', reason: '元のすがたに戻っている');
      expect(await treasures(), 1);
      expect(await dream(), (14, 0));
      await setRow(partner().id, {'dream_miss': 14});
      clock.advance(const Duration(hours: 2));
      await walk(4000);
      clock.nextDay();
      await walk(8000);
      expect(await dream(), (14, 14), reason: '変身していない時間の分では減らない');
      expect(await treasures(), 1);
      // つぎの変身で 15 回にもどり、続きから数える
      await berry();
      expect(await dream(), (15, 14));
    });

    test('変身する前に数え終わった歩数では抽選しない', () async {
      await foundBefore();
      await walk(4000);
      await berry();
      await setRow(partner().id, {'dream_miss': 14});
      await sync();
      expect(await treasures(), 0);
      expect((await findRows()), hasLength(2));
      clock.advance(const Duration(hours: 1));
      await walk(6000);
      expect(await treasures(), 1);
      expect((await findRows()).last['treasure_id'], isNotNull);
    });

    test('歩数を取得できなかった間は「数えた」にしない。あとで取れたら数える', () async {
      await foundBefore();
      await berry();
      await setRow(partner().id, {
        'dream_miss': 14,
        'form_until': DateTime(2026, 12, 21, 12).toIso8601String(),
      });
      clock.setTo(DateTime(2026, 12, 21, 13));
      health.setFailure();
      await sync();
      expect(partner().form, 'normal');
      expect(await treasures(), 0);
      clock.setTo(DateTime(2026, 12, 21, 14));
      await walk(2000);
      expect(await treasures(), 1, reason: '9 時から 14 時の間に変身していた');
    });

    test('時刻が前の日に戻っている間は、何も増えない・減らない', () async {
      await foundBefore();
      await berry();
      clock.nextDay();
      await walk(2000);
      final before = await dream();
      final n = (await findRows()).length;
      clock.setTo(DateTime(2026, 12, 21, 15));
      await walk(10000);
      expect(await dream(), before);
      expect(await findRows(), hasLength(n));
    });

    for (final at in ['rewards', 'energy', 'streak', 'beforeCommit']) {
      test('途中で落ちた（$at）：回数だけ減る・たからものだけ残る、がない。やりなおしても同じ', () async {
        await berry();
        health.setSuccess(10000);
        GameDatabase.debugCrashAt = 'settleWalks:$at';
        try {
          await sync();
        } catch (_) {}
        GameDatabase.debugCrashAt = null;
        await relaunch();
        expect(await findRows(), isEmpty);
        expect(await dream(), (15, 0));
        await sync();
        expect(await treasures(), 1);
        final slot =
            (await findRows()).firstWhere(
                  (r) => r['treasure_id'] != null,
                )['slot']!
                as int;
        expect(await dream(), (14 - slot, 0));
      });
    }

    test('受け取りの途中で落ちても、二重・なくなるがない', () async {
      await berry();
      await walk(10000);
      GameDatabase.debugCrashAt = 'islandClaim:beforeCommit';
      await expectLater(a().claimIslandFinds(), throwsA(isA<SimulatedCrash>()));
      GameDatabase.debugCrashAt = null;
      await relaunch();
      expect(snap().collection.where((r) => r.item.form != null), isEmpty);
      final r = await Future.wait([
        a().claimIslandFinds(),
        a().claimIslandFinds(),
      ]);
      expect(r.where((x) => !x.isEmpty), hasLength(1));
      expect(
        snap().collection.where((r) => r.item.form != null).single.count,
        1,
      );
    });

    test('もう持っている物：出会った回数が増え、その場所のふつうの素材を 1 つ', () async {
      await berry();
      final form = partner().form;
      final db = store().db.rawDatabase;
      for (final i in Collection.treasuresOf(form)) {
        await db.insert('collectibles', {
          'item_id': i.key,
          'kind': 'treasure',
          'source': 'find',
          'first_date': '2026-12-01',
          'pet_name': 'まえの子',
          'seen': 1,
        });
      }
      await setRow(partner().id, {'dream_miss': 14});
      await walk(2000);
      final r = (await findRows()).single;
      expect(r['found'], 1);
      final area = IslandCatalog.area(r['area_id']! as String);
      expect(area.materials, contains(r['material_id']));
      final item = Collection.treasure(r['treasure_id']! as String)!;
      expect(r['story'], contains(item.name));
      final claim = await a().claimIslandFinds();
      expect(claim.newTreasures, isEmpty);
      expect(claim.items, {r['material_id']: 1});
      final got = snap().collection.singleWhere((x) => x.item == item);
      expect(
        (got.count, got.firstDate, got.petName),
        (2, '2026-12-01', 'まえの子'),
      );
      expect(got.waiting, isFalse, reason: '2 回目からは演出を出さない');
    });

    test('歩数の報酬は、変身していてもいなくても同じ', () async {
      Future<String> play(bool dreamy) async {
        await closeDbContainer(c);
        clock.setTo(DateTime(2026, 12, 21, 9));
        health = FakeHealthRepository(steps: 0);
        prefs = await preparePrefs({});
        loc = await tempLocations();
        await open();
        await store().debugSetGrowth(GrowthStage.baby, null);
        await sync();
        // 変身のしかたで、なかよし度・満腹度は変わらないように、形だけ変える
        if (dreamy) await store().debugSetForm(PetForm.werewolf);
        for (final steps in [3000, 10000]) {
          clock.advance(const Duration(hours: 2));
          await walk(steps);
        }
        clock.nextDay();
        await walk(8000);
        if (dreamy) expect(await treasures(), greaterThan(0));
        final s = snap();
        return jsonEncode([
          s.pets.single.energy,
          s.pets.single.affinity,
          s.pets.single.stage.name,
          s.island.points,
          s.totalSteps,
          s.streak.currentStreak,
          {for (final i in s.inventory) i.foodId: i.count},
          s.islandFinds.length,
          for (final t in ['step_days', 'energy_grants'])
            [
              for (final r in await store().db.rawDatabase.query('health.$t'))
                {...r}
                  ..remove('created_at')
                  ..remove('updated_at')
                  ..remove('pet_id'),
            ],
        ]);
      }

      expect(await play(true), await play(false));
    });

    test('お知らせ：はじめての物は名前を書かない・持っている物は名前と素材', () async {
      IslandFindRecord f(String material) => IslandFindRecord(
        date: '2026-12-21',
        slot: 0,
        areaId: 'meadow',
        petId: 'p',
        petName: 'ぽち',
        speciesId: 'sanpodori',
        materialId: material,
        count: material.isEmpty ? 0 : 1,
        story: '',
        claimed: false,
        treasureId: 'night_stone',
        notified: false,
      );
      FindNotice n(String m, Set<String> have) => FindNotice.of(
        finds: [f(m)],
        areas: const [],
        discoveries: const {},
        treasures: have,
      )!;
      final first = n('', const {});
      expect(first.level, NoticeLevel.special);
      expect(first.title, 'ぽちが たからものを 見つけたよ！');
      final again = n('tane', const {'treasure:night_stone'});
      expect(again.items.map((i) => i.name), containsAll(['夜空の石', 'たね']));
    });

    group('きねんひん', () {
      Set<String> keepsakes() => {
        for (final r in snap().collection)
          if (r.item.kind == CollectKind.keepsake) r.item.id,
      };

      test('はじめて達成したときに 1 つだけ。条件に合う子が 1 匹なら、その子', () async {
        // setUp でおとなになっている
        expect(keepsakes(), {'first_eggshell', 'adult_ribbon'});
        final r = snap().collection.first;
        expect(r.source, CollectRecord.achieved);
        expect((r.firstDate, r.petName), ('2026-12-21', partner().name));
        expect(r.waiting, isFalse, reason: '目標のお知らせと一緒に知らせる');
        await berry();
        expect(keepsakes(), contains('dream_bookmark'));
        final n = snap().collection.length;
        await berry();
        await relaunch();
        expect(snap().collection, hasLength(n));
      });

      test('条件に合う子が 2 匹なら、名前は空', () async {
        await store().debugAddResident('ashipo');
        final db = store().db.rawDatabase;
        await db.update('pets', {'affinity': 100000});
        await store().touchPet();
        final r = snap().collection.singleWhere(
          (x) => x.item.id == 'bond_bracelet',
        );
        expect(r.petName, isNull);
        expect(r.firstDate, '2026-12-21');
      });

      test('知らない ID の行は、消さずに出さないだけ', () async {
        await foundBefore();
        await relaunch();
        expect(
          snap().collection.where((r) => r.item.id == 'not_in_catalog'),
          isEmpty,
        );
        expect(
          await store().db.rawDatabase.query(
            'collectibles',
            where: "item_id = 'treasure:not_in_catalog'",
          ),
          hasLength(1),
        );
      });
    });

    for (final from in [12, 13, 14]) {
      group('DB 版 $from → 15', () {
        Future<void> downgrade() async {
          final db = store().db.rawDatabase;
          switch (from) {
            case 12:
              await dropGameV13(db);
            case 13:
              await dropGameV14(db);
            default:
              await dropGameV15(db);
          }
          await db.execute('PRAGMA main.user_version = $from');
          await closeDbContainer(c);
        }

        test('前のデータは変わらない。達成ずみのきねんひん・変身中の子の力は 1 回だけ', () async {
          await store().debugAddResident('ashipo');
          final other = snap().pets.firstWhere((p) => !p.isPartner).id;
          await berry();
          await berry(other);
          // もう 1 匹は、期限が切れたまま（まだ元に戻していない）
          await setRow(other, {'form_until': '2026-12-20T00:00:00.000'});
          await store().db.rawDatabase.update('achievements', {
            'achieved_at': '2026-11-03T08:00:00.000',
          }, where: "id = 'hatch'");
          await walk(5000);
          const added = {
            'warm_date', 'food_growth_date', 'food_growth_today', //
            'dream_form', 'dream_from', 'dream_until', 'dream_left',
            'dream_miss', 'treasure_id', 'dream_settled_at', 'collection_from',
            'revision',
          };
          Future<Map<String, Object?>> dump() async {
            final d = store().db.rawDatabase;
            return {
              for (final t in await d.rawQuery(
                "SELECT name FROM main.sqlite_master WHERE type = 'table' "
                "AND name NOT LIKE 'sqlite_%' AND name != 'collectibles'",
              ))
                t['name']! as String: [
                  for (final r in await d.query(t['name']! as String))
                    {
                      for (final e in r.entries)
                        if (!added.contains(e.key)) e.key: e.value,
                    },
                ],
              for (final t in ['step_days', 'energy_grants'])
                t: await d.query('health.$t'),
            };
          }

          final before = await dump();
          final id = partner().id;
          await downgrade();
          await open();
          expect(await dump(), before);
          expect(await dream(id), (15, 0), reason: '変身中だった子');
          expect(await dream(other), (null, null), reason: '期限切れの子');
          final got = {for (final r in snap().collection) r.item.id: r};
          expect(got.keys, {
            'first_eggshell',
            'adult_ribbon',
            'dream_bookmark',
          });
          expect(got['first_eggshell']!.firstDate, '2026-11-03');
          for (final r in got.values) {
            expect(r.source, CollectRecord.retro);
            expect(r.petName, isNull, reason: '想像で入れない');
            expect(r.waiting, isTrue);
          }
          // 使ったあとに開きなおしても、もう一度は足さない
          await setRow(id, {'dream_left': 2});
          await relaunch();
          expect((await dream(id)).$1, 2);
          expect(snap().collection, hasLength(3));
          clock.advance(const Duration(hours: 1));
          await walk(10000);
          final (left, miss) = await dream(id);
          expect(left, lessThan(2), reason: 'そのまま使える');
          expect(await treasures() == 1 || (left == 0 && miss == 2), isTrue);
          expect(await findRows(), hasLength(5));
        });

        test('途中で落ちても、つぎの起動で全部入る', () async {
          await berry();
          await downgrade();
          for (final at in ['done', 'beforeCommit']) {
            GameDatabase.debugCrashAt = 'startCollection:$at';
            await expectLater(open(), throwsA(anything));
          }
          GameDatabase.debugCrashAt = null;
          await open();
          expect(snap().collection, hasLength(3));
          expect(partner().dreamLeft, 15);
        });
      });
    }

    group('機種変更', () {
      Future<Map<String, Object?>> file() async =>
          (await store().db.read(TransferFile.build)).value!;

      Future<void> restore(Map<String, Object?> d) async {
        await closeDbContainer(c);
        loc = await tempLocations();
        prefs = await preparePrefs({});
        final f = File(loc.transferPath!);
        await f.parent.create(recursive: true);
        await f.writeAsString(jsonEncode(d));
        await open();
      }

      test('思い出の品と残りの回数を引き継ぐ。日付は書かない。未受け取りも入る', () async {
        await berry();
        await walk(10000);
        final left = partner().dreamLeft;
        final d = await file();
        expect(d['format'], 3);
        expect(jsonEncode(d['collectibles']), isNot(contains('2026')));
        final name = partner().name;
        await restore(d);
        expect(partner().dreamLeft, left);
        final t = snap().collection.singleWhere((r) => r.item.form != null);
        expect((t.count, t.petName, t.firstDate), (1, name, null));
        expect(snap().collection, hasLength(4));
        for (final r in snap().collection) {
          expect(r.source, CollectRecord.transfer);
          expect(r.waiting, isFalse);
        }
      });

      test('前の版が作ったファイル：達成からきねんひん、変身中の子に力', () async {
        await berry();
        final d = jsonDecode(jsonEncode(await file())) as Map<String, Object?>
          ..remove('collectibles');
        for (final p in (d['pets']! as List).cast<Map>()) {
          p
            ..remove('dream_left')
            ..remove('dream_miss');
        }
        await restore(d);
        expect(partner().form, isNot('normal'));
        expect(partner().dreamLeft, 15);
        expect(snap().collection, hasLength(3));
        expect(snap().collection.every((r) => r.firstDate == null), isTrue);
      });

      test('思い出の品の行がこわれていても、ほかは引き継ぐ', () async {
        await berry();
        final d = await file();
        d['collectibles'] = [
          'x',
          {'item_id': 3},
          {'item_id': 'treasure:old_key', 'kind': 'treasure', 'count': -4},
        ];
        await restore(d);
        expect(
          snap().collection.singleWhere((r) => r.item.id == 'old_key').count,
          1,
        );
      });
    });

    test('データのリセットで空になる。健康データの削除では残る', () async {
      await berry();
      await walk(10000);
      await a().claimIslandFinds();
      final n = snap().collection.length;
      await store().eraseHealthData();
      expect(snap().collection, hasLength(n));
      await store().resetGameData();
      expect(snap().collection, isEmpty);
      expect(partner().dreamLeft, 0);
    });
  });
}
