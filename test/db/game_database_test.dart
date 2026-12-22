import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:walk_pet/data/db/db_schema.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/game_db_reader.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/models/pet.dart';

import '../helpers/fake_clock.dart';
import 'db_test_support.dart';

/// Phase 1b 1b-2：DB・テーブル・トランザクション（報告書61・62）
void main() {
  late FakeClock clock;
  late StorageLocations loc;

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 10, 10));
    clock.install();
    addTearDown(clock.uninstall);
    loc = await tempLocations();
  });

  Future<GameDatabase> open([StorageLocations? l]) async {
    final db = await GameDatabase.open(testDbFactory, l ?? loc);
    addTearDown(() async {
      try {
        await db.close();
      } catch (_) {}
    });
    return db;
  }

  Future<int> count(DatabaseExecutor db, String table) async =>
      (await db.rawQuery('SELECT COUNT(*) AS n FROM $table')).first['n'] as int;

  group('作成と設定', () {
    test('2 つのファイルにテーブルを作る（ゲーム用・健康データ用）', () async {
      final db = await open();
      expect(File(loc.gameDbPath).existsSync(), isTrue);
      expect(File(loc.healthDbPath).existsSync(), isTrue);
      final r = db.reader;
      Future<Set<String>> tables(String schema) async => {
            for (final row in await r.rawQuery(
                "SELECT name FROM $schema.sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'"))
              row['name'] as String
          };
      // Phase 2a（DB 版 3）で図鑑の発見の記録 discoveries が増えた。
      // Phase 3 簡易版（DB 版 4）で島の開いたエリア island_areas が増えた。
      // Phase 3-2・3-3（DB 版 5）で探索の結果 island_finds・探索素材 island_items が増えた。
      // Phase 4d（DB 版 6）で特殊アイテム special_items・効果 item_boosts・追加分の記録 boost_grants が増えた
      // Phase 4f（DB 版 8）で達成記録 achievements が増えた
      expect(await tables('main'), {
        'meta',
        'pets',
        'inventory',
        'grants',
        'streak',
        'ad_events',
        'discoveries',
        'island_areas',
        'island_finds',
        'island_items',
        'special_items',
        'item_boosts',
        'boost_grants',
        'achievements',
        'rest_days', // Phase 6-5（DB 版 12）
        'collectibles', // Ver.2.1（DB 版 15。思い出の品）
      });
      expect(await tables('health'),
          {'health_meta', 'step_days', 'step_windows', 'energy_grants'});
      expect((await r.rawQuery('PRAGMA main.user_version')).first.values.first,
          DbSchema.gameVersion);
      // Phase 2a で健康データ用 DB も版 2（energy_grants.applied を追加）
      expect((await r.rawQuery('PRAGMA health.user_version')).first.values.first,
          DbSchema.healthVersion);
      expect(db.healthStatus, HealthDbStatus.created);
      final meta = await GameDbReader.readMeta(r);
      final hmeta = await GameDbReader.readHealthMeta(r);
      expect(meta['migration_state'], 'none');
      expect(hmeta['pair_id'], meta['pair_id']);
      expect(hmeta['ledger_start_date'], '2026-12-10');
    });

    test('両方とも rollback journal（DELETE）・synchronous FULL。健康データは secure_delete', () async {
      final db = await open();
      for (final s in ['main', 'health']) {
        expect((await db.reader.rawQuery('PRAGMA $s.journal_mode')).first.values.first,
            'delete');
        expect((await db.reader.rawQuery('PRAGMA $s.synchronous')).first.values.first, 2);
      }
      expect((await db.reader.rawQuery('PRAGMA health.secure_delete')).first.values.first, 1);
    });

    test('WAL になっていたら設定の確認で止める（複数ファイルの原子性が保証されないため）', () async {
      final db = await open();
      await db.rawDatabase.rawQuery('PRAGMA health.journal_mode = WAL');
      expect(() => GameDatabase.verifyConfiguration(db.reader),
          throwsA(isA<DbConfigurationError>()));
    });

    test('版 5 の DB を上書き更新：表と列が足され、育成・島のデータはそのまま（Phase 4d・4e・4f）', () async {
      await Directory(p.dirname(loc.gameDbPath)).create(recursive: true);
      final old = await testDbFactory.openDatabase(
        loc.gameDbPath,
        options: OpenDatabaseOptions(
          version: 5,
          onCreate: (db, _) async {
            for (final sql in [
              ...DbSchema.gameV1,
              ...DbSchema.gameV2,
              ...DbSchema.gameV3,
              ...DbSchema.gameV4,
              ...DbSchema.gameV5,
            ]) {
              await db.execute(sql);
            }
            await db.insert('meta', {
              'id': 1,
              'pair_id': 'pair-old',
              'created_at': '2026-12-01T00:00:00.000',
              'island_points': 12345,
            });
            await db.insert('streak', {'id': 1});
            await db.insert('pets', {
              'id': 'pet_001',
              'species_id': 'sanpodori',
              'nickname': 'ぴよすけ',
              'stage': 'stage2',
              'exp': 0,
              'form': 'normal',
              'is_partner': 1,
              'created_at': '2026-12-01T00:00:00.000',
              'updated_at': '2026-12-01T00:00:00.000',
              'growth_stage': 'child',
              'stage_seen': 'child',
              'energy': 40000,
              'affinity': 77,
            });
            await db.insert('island_finds', {
              'local_date': '2026-12-09',
              'slot': 0,
              'area_id': 'meadow',
              'pet_id': 'pet_001',
              'pet_name': 'ぴよすけ',
              'species_id': 'sanpodori',
              'material_id': 'clover',
              'count': 1,
              'story': 'むかしの探索',
              'created_at': '2026-12-09T10:00:00.000',
            });
          },
        ),
      );
      await old.close();
      final db = await open();
      final r = db.reader;
      expect((await r.rawQuery('PRAGMA main.user_version')).first.values.first,
          DbSchema.gameVersion);
      final pet = (await r.query('pets')).single;
      expect(pet['energy'], 40000);
      expect(pet['affinity'], 77);
      // 版 7（Phase 4e）：なでたときの機嫌の列。最初は 0・なし
      expect(pet['pat_streak'], 0);
      expect(pet['pat_at'], isNull);
      expect(pet['sulk_date'], isNull);
      expect((await r.query('meta')).single['island_points'], 12345);
      final find = (await r.query('island_finds')).single;
      expect(find['story'], 'むかしの探索');
      expect(find['boost'], isNull);
      // 版 8（Phase 4f）：特別な発見の列は前の回ではなし。達成記録は開いただけでは作らない
      expect(find['gift_item'], isNull);
      expect(await count(r, 'achievements'), 0);
      expect(await count(r, 'special_items'), 0);
      expect(await count(r, 'item_boosts'), 0);
    });

    test('2 回目に開いたときは作り直さない（同じ組の ID・データが残る）', () async {
      final db = await open();
      final pair = db.pairId;
      await db.write('t', (w) => w.txn.insert('inventory', {'item_id': 'kinomi', 'count': 2}));
      await db.close();
      final db2 = await open();
      expect(db2.pairId, pair);
      expect(db2.healthStatus, HealthDbStatus.reused);
      expect(await GameDbReader.readInventory(db2.reader), {'kinomi': 2});
    });
  });

  group('制約・一意キー', () {
    test('個数・EXP・歩数はマイナスにできない／段階・変身は決まった値だけ', () async {
      final db = await open();
      Future<void> bad(String table, Map<String, Object?> v) => expectLater(
          db.write('t', (w) => w.txn.insert(table, v)), throwsA(anything));
      await bad('inventory', {'item_id': 'kinomi', 'count': -1});
      final pet = GameDbReader.petRow(Pet.defaultPet, now: 'x');
      await bad('pets', {...pet, 'exp': -1});
      await bad('pets', {...pet, 'stage': 'stage9'});
      await bad('pets', {...pet, 'form': 'dragon'});
      await bad('health.step_days', {'local_date': 'd', 'steps': -5, 'status': 'open'});
      await bad('health.step_days', {'local_date': 'd', 'status': 'unknown'});
      expect(await count(db.reader, 'inventory'), 0);
    });

    test('同じ付与 ID は 1 回だけ（INSERT OR IGNORE を changes() で判定）', () async {
      final db = await open();
      final g = {'grant_id': 'reward:2026-12-10:kinomi', 'kind': 'reward', 'created_at': 'x'};
      final r = await db.write('t', (w) async =>
          [await w.insertOrIgnore('grants', g), await w.insertOrIgnore('grants', g)]);
      expect(r.value, [true, false]);
      expect(await count(db.reader, 'grants'), 1);
    });

    test('広告の視聴ごとの ID：同じ視聴の同じ出来事（報酬）は 1 回だけ記録される', () async {
      final db = await open();
      final ev = {
        'session_id': GameDatabase.newId(),
        'format': 'rewarded',
        'placement': 'inventory',
        'event': 'rewarded',
        'local_date': '2026-12-10',
        'created_at': 'x',
      };
      final r = await db.write('t', (w) async =>
          [await w.insertOrIgnore('ad_events', ev), await w.insertOrIgnore('ad_events', ev)]);
      expect(r.value, [true, false]);
      expect(await GameDbReader.readAdRewardCount(db.reader, '2026-12-10'), 1);
    });
  });

  group('トランザクション（2 つのファイルにまたがる）', () {
    Future<void> writeBoth(GameDatabase db) => db.write('both', (w) async {
          await w.txn.insert('inventory', {'item_id': 'kinomi', 'count': 1});
          w.checkpoint('afterGame');
          await w.txn.insert('health.step_days',
              {'local_date': '2026-12-10', 'steps': 100, 'status': 'open'});
        });

    test('途中で例外 → 両方のファイルとも何も変わらない', () async {
      final db = await open();
      final rev = await db.revision();
      for (final point in ['both:afterGame', 'both:beforeCommit']) {
        GameDatabase.debugCrashAt = point;
        await expectLater(writeBoth(db), throwsA(isA<SimulatedCrash>()));
        expect(await count(db.reader, 'inventory'), 0, reason: point);
        expect(await count(db.reader, 'health.step_days'), 0, reason: point);
        expect(await db.revision(), rev, reason: point);
      }
      GameDatabase.debugCrashAt = null;
      await writeBoth(db);
      expect(await count(db.reader, 'inventory'), 1);
      expect(await count(db.reader, 'health.step_days'), 1);
    });

    test('コミット前に強制終了（変更がファイルに書き出され、journal が残った状態）→ 次に開くと両方とも元に戻る',
        () async {
      final db = await open();
      await db.write('seed', (w) => w.txn.insert('inventory', {'item_id': 'seed', 'count': 1}));
      // メモリに置ける量を最小にして、コミット前でも変更が DB ファイルに書き出されるようにする
      await db.rawDatabase.rawQuery('PRAGMA main.cache_size = 1');
      await db.rawDatabase.rawQuery('PRAGMA health.cache_size = 1');
      final crashDir = await Directory.systemTemp.createTemp('walkpet_crash_');
      addTearDown(() => crashDir.delete(recursive: true));
      final crashLoc = StorageLocations.inDirectory(crashDir.path);
      await Directory(p.dirname(crashLoc.healthDbPath)).create(recursive: true);
      final gameBefore = await File(loc.gameDbPath).readAsBytes();
      var journalsSeen = 0;
      var gameFileChanged = false;

      await expectLater(
        db.rawDatabase.transaction((txn) async {
          for (var i = 0; i < 300; i++) {
            await txn.insert('inventory', {'item_id': 'item_${i.toString().padLeft(4, '0')}x' * 4, 'count': i});
            await txn.insert('health.step_days',
                {'local_date': 'd$i' * 8, 'steps': i, 'status': 'open'});
          }
          // ここで電源が切れた・強制終了したとみなし、その瞬間のファイルを写す
          for (final (from, to) in [
            (loc.gameDbPath, crashLoc.gameDbPath),
            (loc.healthDbPath, crashLoc.healthDbPath),
          ]) {
            await File(from).copy(to);
            final j = File('$from-journal');
            if (j.existsSync()) {
              journalsSeen++;
              await j.copy('$to-journal');
            }
          }
          gameFileChanged = !_sameBytes(await File(crashLoc.gameDbPath).readAsBytes(), gameBefore);
          throw StateError('rollback');
        }),
        throwsA(isA<StateError>()),
      );

      expect(journalsSeen, 2, reason: '両方のファイルに journal がある（書き込み途中）');
      expect(gameFileChanged, isTrue, reason: 'コミット前の変更が DB ファイルに書き出されている');

      // 写したファイルを開く → SQLite が journal から元に戻す
      final recovered = await open(crashLoc);
      expect(await GameDbReader.readInventory(recovered.reader), {'seed': 1});
      expect(await count(recovered.reader, 'health.step_days'), 0);
      expect(File('${crashLoc.gameDbPath}-journal').existsSync(), isFalse);
      expect(File('${crashLoc.healthDbPath}-journal').existsSync(), isFalse);
    });

    test('同時に 5 つの書き込み → 1 つずつ実行され、最新の値に対して更新される・版は毎回増える', () async {
      final db = await open();
      await db.write('seed', (w) => w.txn.insert('inventory', {'item_id': 'kinomi', 'count': 0}));
      final results = await Future.wait(List.generate(
          5,
          (_) => db.write('inc', (w) async {
                final c = (await w.txn.query('inventory')).first['count'] as int;
                await Future<void>.delayed(Duration.zero);
                await w.txn.update('inventory', {'count': c + 1});
                return c + 1;
              })));
      expect(await GameDbReader.readInventory(db.reader), {'kinomi': 5});
      expect(results.map((r) => r.value).toSet(), {1, 2, 3, 4, 5});
      final revs = results.map((r) => r.revision).toList();
      expect(revs.toSet().length, 5);
      // 版の大きい結果だけを画面に反映する（古い結果で上書きしない）
      final gate = SnapshotRevisionGate();
      final accepted = [
        for (final r in results.reversed)
          if (gate.accept(r.revision)) r.value
      ];
      expect(accepted, [results.last.value]);
      expect(gate.accept(revs.first), isFalse);
    });
  });

  group('健康データ用 DB の組の確認・復元', () {
    test('バックアップから復元（ゲーム用だけ戻り、健康データ用がない）→ ゲームデータはそのまま、台帳は反映済みの日の翌日から',
        () async {
      final db = await open();
      await db.write('t', (w) async {
        await w.txn.insert('inventory', {'item_id': 'kinomi', 'count': 3});
        await w.txn.update('meta',
            {'migration_state': 'done', 'ledger_synced_through': '2026-12-09'});
      });
      await db.close();
      for (final s in ['', ...StorageLocations.sidecarSuffixes]) {
        final f = File('${loc.healthDbPath}$s');
        if (f.existsSync()) f.deleteSync();
      }
      final db2 = await open();
      expect(db2.healthStatus, HealthDbStatus.createdForExistingGame);
      expect(await GameDbReader.readInventory(db2.reader), {'kinomi': 3});
      final h = await GameDbReader.readHealthMeta(db2.reader);
      expect(h['ledger_start_date'], '2026-12-10');
      expect(h['reset_reason'], 'restored_without_health');
      expect(await GameDbReader.readCumulativeSteps(db2.reader), 0);
    });

    test('別のゲームデータと組の健康データ用 DB → 消さずに脇に置き、作り直す', () async {
      final other = StorageLocations.inDirectory(
          (await Directory.systemTemp.createTemp('walkpet_other_')).path);
      final db = await open();
      await db.write('t', (w) => w.txn.insert('inventory', {'item_id': 'kinomi', 'count': 1}));
      await db.close();
      final o = await open(other);
      await o.close();
      await File(other.healthDbPath).copy(loc.healthDbPath);
      final db2 = await open();
      expect(db2.healthStatus, HealthDbStatus.setAsideAndRecreated);
      expect((await GameDbReader.readHealthMeta(db2.reader))['pair_id'], db2.pairId);
      expect(await GameDbReader.readInventory(db2.reader), {'kinomi': 1});
      final aside = Directory(p.dirname(loc.healthDbPath))
          .listSync()
          .where((e) => p.basename(e.path).contains('.setaside-'));
      expect(aside, isNotEmpty);
      await Directory(p.dirname(p.dirname(other.healthDbPath))).delete(recursive: true);
    });

    test('開き直したとき前の接続が残っていた（Android で戻るで閉じた後）：'
        '健康データ用 DB を脇に置かずにそのまま使う', () async {
      // 実機（エミュレーター）で見つけた不具合：前の接続は ATTACH 済みで「使用中」のエラーになり、
      // 壊れたとみなして健康データ用 DB を脇に置いていた
      final db = await open();
      await db.write('t', (w) async {
        await w.txn.insert('inventory', {'item_id': 'kinomi', 'count': 1});
        await w.txn.update('health.health_meta', {'legacy_lifetime_steps': 1234});
      });
      final setAside = await GameDatabase.configureForTest(db.rawDatabase, loc);
      expect(setAside, isFalse);
      final aside = Directory(p.dirname(loc.healthDbPath))
          .listSync()
          .where((e) => p.basename(e.path).contains('.setaside-'));
      expect(aside, isEmpty, reason: '健康データ用 DB は脇に置かない');
      expect(
        (await GameDbReader.readHealthMeta(db.reader))['legacy_lifetime_steps'],
        1234,
      );
      expect(await GameDbReader.readInventory(db.reader), {'kinomi': 1});
    });

    test('健康データ用 DB が壊れている → ゲームデータには触れず、健康データ用だけ作り直す', () async {
      final db = await open();
      await db.write('t', (w) => w.txn.insert('inventory', {'item_id': 'kinomi', 'count': 1}));
      await db.close();
      await File(loc.healthDbPath).writeAsString('this is not a database' * 100);
      final db2 = await open();
      expect(db2.healthStatus, HealthDbStatus.setAsideAndRecreated);
      expect(await GameDbReader.readInventory(db2.reader), {'kinomi': 1});
    });

    test('ゲーム用 DB が壊れている → 開くのをやめる（作り直さない・ファイルを消さない）', () async {
      final db = await open();
      await db.close();
      final garbage = 'broken' * 1000;
      await File(loc.gameDbPath).writeAsString(garbage);
      await expectLater(GameDatabase.open(testDbFactory, loc), throwsA(anything));
      expect(await File(loc.gameDbPath).readAsString(), garbage);
    });

    test('新しい版のアプリが作った DB → 開くのをやめる（消さない）', () async {
      final db = await open();
      await db.rawDatabase
          .rawQuery('PRAGMA main.user_version = ${DbSchema.gameVersion + 1}');
      await db.close();
      await expectLater(GameDatabase.open(testDbFactory, loc),
          throwsA(isA<DbConfigurationError>()));
      expect(File(loc.gameDbPath).existsSync(), isTrue);
    });
  });

  group('リセットと削除', () {
    Future<GameDatabase> seeded() async {
      final db = await open();
      await db.write('seed', (w) async {
        await w.txn.insert('pets',
            GameDbReader.petRow(Pet.defaultPet.copyWith(exp: 7), now: 'x'));
        await w.txn.insert('inventory', {'item_id': 'kinomi', 'count': 2});
        await w.txn.insert('ad_events', {
          'session_id': 's1', 'format': 'rewarded', 'placement': 'inventory',
          'event': 'rewarded', 'local_date': '2026-12-10', 'created_at': 'x'});
        await w.txn.insert('health.step_days',
            {'local_date': '2026-12-10', 'steps': 4000, 'counted_steps': 4000, 'status': 'open'});
        await w.txn.update('health.health_meta', {'legacy_lifetime_steps': 9000});
        await w.txn.update('meta', {'migration_state': 'done'});
      });
      return db;
    }

    test('データのリセット：育成データは初期状態、移行完了の印と広告の履歴は残る', () async {
      final db = await seeded();
      await db.resetGameData(
          defaultPetRow: GameDbReader.petRow(Pet.defaultPet, now: 'x'));
      expect((await GameDbReader.readPet(db.reader))!.exp, 0);
      expect(await GameDbReader.readInventory(db.reader), isEmpty);
      expect(await GameDbReader.readCumulativeSteps(db.reader), 0);
      expect(await db.isMigrated(), isTrue);
      expect(await GameDbReader.readAdRewardCount(db.reader, '2026-12-10'), 1);
    });

    test('健康データの完全な削除：ファイルごと作り直し、ゲームデータは残る', () async {
      final db = await seeded();
      await File('${loc.healthDbPath}.setaside-1').writeAsString('old');
      await db.eraseHealthData();
      expect(await GameDbReader.readCumulativeSteps(db.reader), 0);
      expect((await GameDbReader.readHealthMeta(db.reader))['reset_reason'], 'erased');
      expect(File('${loc.healthDbPath}.setaside-1').existsSync(), isFalse);
      expect((await GameDbReader.readPet(db.reader))!.exp, 7);
      expect(await GameDbReader.readInventory(db.reader), {'kinomi': 2});
      await GameDatabase.verifyConfiguration(db.reader);
    });
  });

  test('日付の計算は夏時間でも日付だけで行う（時刻を足さない）', () {
    expect(GameDatabase.nextDate('2026-12-31'), '2027-01-01');
    expect(GameDatabase.nextDate('2026-03-08'), '2026-03-09');
    expect(GameDatabase.nextDate('2028-02-28'), '2028-02-29');
    expect(DbSchema.gameDataTables, isNot(contains('ad_events')));
  });
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
