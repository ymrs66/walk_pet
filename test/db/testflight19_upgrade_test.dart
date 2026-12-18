// いまの TestFlight（2.0.0+19・2351148・DB 版 8）のデータから、いまの版へ直接上書き更新する（報告書 103）。
// データの作り方は test/fixtures/testflight19/README.md。作り物で、個人の情報は入っていない。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:walk_pet/data/db/db_schema.dart';
import 'package:walk_pet/data/db/dev_sandbox.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/pet_care.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import 'db_test_support.dart';

const _fixture = 'test/fixtures/testflight19';

typedef Dump = Map<String, List<Map<String, Object?>>>;

/// 開いただけで進む値：書き込みの回数の目印と、連続記録を数え始める点（Phase 6-5）
const _moved = {
  'meta.revision',
  'streak.anchor_date',
  'streak.anchor_streak',
  'streak.anchor_run_start',
};

void main() {
  late FakeClock clock;
  late StorageLocations loc;
  late SharedPreferences prefs;
  late FakeHealthRepository health;

  void copyFixture(String from, StorageLocations to) {
    Directory(p.dirname(to.healthDbPath)).createSync(recursive: true);
    File('$from/walkpet.db').copySync(to.gameDbPath);
    File('$from/no_backup/walkpet_health.db').copySync(to.healthDbPath);
  }

  setUp(() async {
    // 最後に遊んだ日（12-07）の次の日に、更新したアプリを開く
    clock = FakeClock(DateTime(2026, 12, 8, 10))..install();
    addTearDown(clock.uninstall);
    loc = await tempLocations();
    copyFixture(_fixture, loc);
    copyFixture('$_fixture/dev_sandbox', DevSandbox.locationsFor(loc));
    prefs = await preparePrefs({
      for (final e
          in (jsonDecode(File('$_fixture/prefs.json').readAsStringSync())
                  as Map<String, dynamic>)
              .entries)
        e.key: e.value as Object,
    });
    health = FakeHealthRepository(steps: 0);
  });

  Future<Dump> dump(String path) async {
    final db = await testDbFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
    );
    try {
      return {
        for (final r in await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%'",
        ))
          r['name'] as String: await db.query(
            r['name'] as String,
            orderBy: 'rowid',
          ),
      };
    } finally {
      await db.close();
    }
  }

  Future<int> version(String path) async {
    final db = await testDbFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
    );
    final v = (await db.rawQuery('PRAGMA user_version')).first.values.first;
    await db.close();
    return v! as int;
  }

  /// 前からある表・行・列が、ぜんぶ同じ（行や列が増えるのはよい）
  void expectKept(Dump old, Dump now, {Set<String> except = const {}}) {
    for (final e in old.entries) {
      final rows = now[e.key];
      expect(rows, isNotNull, reason: '${e.key} がない');
      expect(rows!.length, greaterThanOrEqualTo(e.value.length), reason: e.key);
      for (var i = 0; i < e.value.length; i++) {
        for (final col in e.value[i].keys) {
          if (except.contains('${e.key}.$col')) continue;
          expect(rows[i][col], e.value[i][col], reason: '${e.key}[$i].$col');
        }
      }
    }
  }

  Future<ProviderContainer> open() async {
    final c = await createDbContainer(
      prefs: prefs,
      health: health,
      locations: loc,
    );
    c.listen(stepProvider, (_, _) {});
    return c;
  }

  test('データの前提：DB 版 8・ペット 7 匹・使用中のどうぐ・変身の途中・広告の履歴', () async {
    expect(await version(loc.gameDbPath), 8);
    final old = await dump(loc.gameDbPath);
    expect(old['pets'], hasLength(7));
    expect(old['pets']!.where((r) => r['form'] != 'normal'), hasLength(1));
    expect(old['item_boosts']!.where((r) => r['ended_at'] == null).length, 2);
    for (final t in [
      'inventory',
      'special_items',
      'island_finds',
      'island_items',
      'island_areas',
      'achievements',
      'ad_events',
      'grants',
      'discoveries',
    ]) {
      expect(old[t], isNotEmpty, reason: '$t が空だと、残ったことを確かめられない');
    }
    final h = await dump(loc.healthDbPath);
    expect(h['step_days'], isNotEmpty);
    expect(h['energy_grants'], isNotEmpty);
  });

  test('開くだけ：全部の表・行・列がそのまま。歩数台帳も同じ。育成中のまま・空腹にしない', () async {
    final old = await dump(loc.gameDbPath);
    final oldHealth = await dump(loc.healthDbPath);
    final c = await open();
    final s = (c.read(gameStoreProvider) as DbGameStore).snapshot;
    expect(s.pets, hasLength(7));
    for (final pet in s.pets) {
      expect(pet.isFree, isFalse, reason: '自動で島へ送り出さない');
      expect(pet.satiety, inInclusiveRange(50, 100));
    }
    expect(s.boosts.where((b) => !b.ended), hasLength(2));
    expect(s.boosts.every((b) => b.used == 1200), isTrue);
    expect(PetCare.raising(s.pets), 7, reason: '枠（5）より多くても減らさない');
    await closeDbContainer(c);
    expect(await version(loc.gameDbPath), DbSchema.gameVersion);
    // meta.revision は書き込みの回数の目印
    // streak.anchor_*：連続記録を数え始める点だけ、開いた日の前の日へ進む（Phase 6-5）
    expectKept(
      old,
      await dump(loc.gameDbPath),
      except: _moved,
    );
    expectKept(oldHealth, await dump(loc.healthDbPath));
  });

  test('同期・再起動をくり返しても二重にならない。新しく歩いた分だけ、使用中のどうぐごと続きから', () async {
    final old = await dump(loc.gameDbPath);
    int energyOf(List<PetGrowth> pets, String id) =>
        pets.firstWhere((x) => x.id == id).energy;
    final partner =
        old['pets']!.firstWhere((r) => r['is_partner'] == 1)['id'] as String;
    final before =
        old['pets']!.firstWhere((r) => r['id'] == partner)['energy'] as int;
    var c = await open();
    final items = <Map<String, int>>[];
    for (var i = 0; i < 3; i++) {
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      final s = c.read(gameStoreProvider).snapshot;
      expect(energyOf(s.pets, partner), before);
      items.add(s.specialItems);
      await closeDbContainer(c);
      c = await open();
    }
    expect(items[1], items[0], reason: '達成のごほうびは 1 回だけ');
    expect(items[2], items[0]);

    health.steps = 1000;
    await c.read(gameActionsProvider).sync(SyncReason.launch);
    await c.read(gameActionsProvider).sync(SyncReason.launch);
    final s = c.read(gameStoreProvider).snapshot;
    expect(energyOf(s.pets, partner), before + 2000, reason: '2 倍のどうぐの途中');
    expect(
      s.boosts.firstWhere((b) => b.petId == partner).used,
      2200,
      reason: '1,200 歩の続きから',
    );
    for (final r in old['pets']!.where((r) => r['id'] != partner)) {
      expect(energyOf(s.pets, r['id'] as String), r['energy']);
    }
  });

  test('数日あけて更新：連続記録・さいこう・券は減らない。あいだの歩数は入らず、新しい歩数だけ届く（Phase 6-5）', () async {
    final old = await dump(loc.gameDbPath);
    final streak = old['streak']!.single;
    clock.setTo(DateTime(2026, 12, 13, 10));
    for (final d in ['07', '08', '09', '10', '11', '12']) {
      health.history['2026-12-$d'] = 20000;
    }
    health.steps = 1200;
    final c = await open();
    final before = c.read(gameStoreProvider).snapshot;
    expect(before.streak.currentStreak, streak['current_streak']);
    await c.read(gameActionsProvider).sync(SyncReason.launch);
    final s = c.read(gameStoreProvider).snapshot;
    expect(s.streak.currentStreak, (streak['current_streak']! as int) + 1);
    expect(
      s.streak.restTickets,
      greaterThanOrEqualTo(streak['rest_tickets']! as int),
    );
    expect(
      s.streak.bestStreak,
      greaterThanOrEqualTo(streak['best_streak']! as int),
    );
    expect(s.totalSteps, before.totalSteps + 1200);
    expect(
      s.island.points - before.island.points,
      1800,
      reason: '1,200 歩 × 使用中の島のどうぐ（1.5 倍）',
    );
    expect(health.rangeCalls, isEmpty);
  });

  test('前の達成・広告の履歴・探索の結果は、更新後に遊んでも書きかわらない', () async {
    final old = await dump(loc.gameDbPath);
    final c = await open();
    final a = c.read(gameActionsProvider);
    await a.sync(SyncReason.launch);
    await a.feedPet('kinomi');
    final resident = c
        .read(gameStoreProvider)
        .snapshot
        .pets
        .firstWhere((x) => PetCare.sendBlock(x, 7) == null);
    expect(await a.sendToIsland(resident.id), isNull);
    await closeDbContainer(c);
    final now = await dump(loc.gameDbPath);
    Dump only(Dump d, List<String> t) => {for (final x in t) x: d[x]!};
    expectKept(
      only(old, ['achievements', 'ad_events', 'grants', 'discoveries']),
      now,
      except: {'achievements.seen'},
    );
    // 受け取りずみの印のほかは、前の結果のまま
    String key(Map<String, Object?> r) => '${r['local_date']}/${r['slot']}';
    final finds = {for (final r in now['island_finds']!) key(r): r};
    for (final r in old['island_finds']!) {
      for (final col in r.keys) {
        expect(finds[key(r)]?[col], r[col], reason: '${key(r)} $col');
      }
    }
    final ids = [for (final r in now['achievements']!) r['id']];
    expect(ids.toSet().length, ids.length);
  });

  test('ふだんのデータと開発用データは別のまま。片方の更新・操作が、もう片方に出ない', () async {
    final devLoc = DevSandbox.locationsFor(loc);
    final oldDev = await dump(devLoc.gameDbPath);
    final c = await open();
    await c.read(gameActionsProvider).sync(SyncReason.launch);
    await closeDbContainer(c);
    expect(await version(devLoc.gameDbPath), 8, reason: 'ふだんの更新で、開発用は触らない');
    final normal = await dump(loc.gameDbPath);

    final dev = await DevSandbox.open(testDbFactory, loc);
    expect(dev.snapshot.growth.name, 'かいはつ');
    expect(dev.snapshot.pets, hasLength(2));
    await dev.debugSetSatiety(3);
    await dev.debugAddSpecialItem('boost_shoes', 5);
    await dev.db.close();
    expectKept(
      oldDev,
      await dump(devLoc.gameDbPath),
      except: {..._moved, 'special_items.count'},
    );
    final after = await dump(loc.gameDbPath);
    expect(after, normal, reason: '開発用の操作は、ふだんのデータに出ない');
  });

  test('更新の途中で失敗しても、前のデータのまま。次に開けば更新できる', () async {
    final old = await dump(loc.gameDbPath);
    final db = await testDbFactory.openDatabase(
      loc.gameDbPath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    // 版 9 の列の途中まで足したところで落ちる（SQLite の版上げは 1 つのトランザクション）
    await expectLater(
      db.transaction((t) async {
        await t.execute(DbSchema.gameV9.first);
        await t.execute('PRAGMA user_version = 9');
        throw StateError('強制終了');
      }),
      throwsStateError,
    );
    await db.close();
    expect(await version(loc.gameDbPath), 8);
    expect(await dump(loc.gameDbPath), old);
    final c = await open();
    expect(c.read(gameStoreProvider).snapshot.pets, hasLength(7));
  });
}
