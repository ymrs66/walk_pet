// TestFlight Build 18（ab04223・DB 版 5）のデータから、いまの版（DB 版 8）へ直接上書き更新する（報告書 91）。
//
// test/fixtures/build18/ は Build 18 のコードそのもので 6 日分遊んで作ったデータ
// （歩数・ふれあい・ごはん・島の探索と受け取り・素材の使用・たまごを迎える・住人・パートナー交代・再起動）。
// 作り物のデータで、個人の情報は入っていない。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:walk_pet/data/db/db_schema.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/achievements/achievements.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import 'db_test_support.dart';

const _fixture = 'test/fixtures/build18';

void main() {
  late FakeClock clock;
  late StorageLocations loc;
  late FakeHealthRepository health;
  late Map<String, dynamic> summary;
  late Map<String, Object> prefsValues;

  setUp(() async {
    // Build 18 で最後に遊んだ日（12-06）の次の日に、更新したアプリを開く
    clock = FakeClock(DateTime(2026, 12, 7, 10))..install();
    addTearDown(clock.uninstall);
    loc = await tempLocations();
    await Directory(p.dirname(loc.healthDbPath)).create(recursive: true);
    File('$_fixture/walkpet.db').copySync(loc.gameDbPath);
    File('$_fixture/no_backup/walkpet_health.db').copySync(loc.healthDbPath);
    summary =
        jsonDecode(File('$_fixture/summary.json').readAsStringSync())
            as Map<String, dynamic>;
    prefsValues = {
      for (final e
          in (jsonDecode(File('$_fixture/prefs.json').readAsStringSync())
                  as Map<String, dynamic>)
              .entries)
        e.key: e.value as Object,
    };
    health = FakeHealthRepository(steps: 0);
  });

  /// 更新前の表の中身（そのままの行）
  Future<Map<String, List<Map<String, Object?>>>> dumpOld() async {
    final db = await testDbFactory.openDatabase(
      loc.gameDbPath,
      options: OpenDatabaseOptions(readOnly: true),
    );
    try {
      expect(
        (await db.rawQuery('PRAGMA user_version')).first.values.first,
        5,
        reason: 'Build 18 は DB 版 5',
      );
      final tables = [
        for (final r in await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%'",
        ))
          r['name'] as String,
      ];
      return {for (final t in tables) t: await db.query(t, orderBy: 'rowid')};
    } finally {
      await db.close();
    }
  }

  test('Build 18 → DB 版 12：消さずに上書き更新。前のデータは 1 つも変わらない', () async {
    final old = await dumpOld();
    final prefs = await preparePrefs(prefsValues);
    final c = await createDbContainer(
      prefs: prefs,
      health: health,
      locations: loc,
    );
    final r = (c.read(gameStoreProvider) as DbGameStore).db.reader;
    expect(
      (await r.rawQuery('PRAGMA main.user_version')).first.values.first,
      DbSchema.gameVersion,
    );
    // Ver.2.1 で版 13（ごはんで育つ量）・版 14（たまごをあたためた日）・
    // 版 15（思い出の品）。版 12 までの分は変わらない
    expect(DbSchema.gameVersion, 15);
    // 前からある表・列・行は、開いただけでは 1 つも変わらない（列が足されるだけ）
    for (final e in old.entries) {
      final now = await r.query(e.key, orderBy: 'rowid');
      expect(now.length, e.value.length, reason: '${e.key} の行数');
      for (var i = 0; i < now.length; i++) {
        for (final col in e.value[i].keys) {
          // 書き込みの回数の目印。満腹度の はじめの値を入れた分だけ進む（Phase 4m）
          if (e.key == 'meta' && col == 'revision') continue;
          // 連続記録を数え始める点は、開いた日の前の日へ進む（Phase 6-5）。表示の値は下と
          // daily_steps_test で確かめる
          if (e.key == 'streak' && col.startsWith('anchor_')) continue;
          expect(now[i][col], e.value[i][col], reason: '${e.key}[$i].$col');
        }
      }
    }
    // 画面で使う形でも同じ
    final s = c.read(gameStoreProvider).snapshot;
    final pets = summary['pets'] as List;
    expect(s.pets, hasLength(pets.length));
    for (final want in pets.cast<Map<String, dynamic>>()) {
      final got = s.pets.firstWhere((x) => x.id == want['id']);
      expect(got.speciesId, want['species']);
      expect(got.name, want['name']);
      expect(got.stage.name, want['stage']);
      expect(got.branch, want['branch']);
      expect(got.energy, want['energy']);
      expect(got.affinity, want['affinity']);
      expect(got.isPartner, want['partner']);
      // 版 7 で足した列は、前のペットでは「まだ なでていない」
      expect(got.patStreak, 0);
      expect(got.sulkedToday, isFalse);
      // 版 9：更新してすぐ空腹にしない
      expect(got.satiety, inInclusiveRange(50, 100));
    }
    expect({
      for (final i in s.inventory) i.foodId: i.count,
    }, (summary['inventory'] as Map).cast<String, int>());
    expect(s.islandItems, (summary['islandItems'] as Map).cast<String, int>());
    expect(s.islandFinds, hasLength(summary['finds']));
    expect(s.islandFinds.every((f) => f.claimed), isTrue);
    // 版 11（Phase 6-3）：前の発見は「見つかった・お知らせずみ」。あとからお知らせを出さない
    expect(s.islandFinds.every((f) => f.found && f.notified), isTrue);
    expect(s.island.unannounced, isEmpty);
    expect(
      s.discoveries,
      containsAll((summary['discoveries'] as List).cast<String>()),
    );
    expect(s.totalSteps, summary['totalSteps']);
    expect(s.specialItems.values.fold(0, (a, b) => a + b), 0);
    expect(s.boosts, isEmpty);
  });

  test('更新後の最初の書き込みで、満たしている目標を 1 回だけ認定。再起動・同期を重ねても増えない', () async {
    final prefs = await preparePrefs(prefsValues);
    var c = await createDbContainer(
      prefs: prefs,
      health: health,
      locations: loc,
    );
    c.listen(stepProvider, (_, _) {});
    GameStore store() => c.read(gameStoreProvider);
    final energyBefore = {
      for (final x in store().snapshot.pets) x.id: x.energy,
    };

    // 同じ日の同じ歩数を何度読んでも、エネルギーは二重に入らない
    health.setSuccess(0);
    await c.read(gameActionsProvider).sync(SyncReason.launch);
    final first = store().snapshot;
    final ids = first.achievements.map((a) => a.id).toSet();
    // Build 18 のデータで満たしている目標（ふ化・こども・おとな・図鑑・なかよし 30・住人 3）
    expect(
      ids,
      containsAll({'hatch', 'grow_child', 'grow_adult'}),
      reason: '前から満たしていた目標',
    );
    expect(ids.length, first.achievements.length, reason: '同じ目標は 1 件だけ');
    // ごほうびは目標ごとに 1 回だけ
    final rewards = <String, int>{};
    for (final a in first.achievements) {
      if (a.reward != null) rewards[a.reward!] = (rewards[a.reward!] ?? 0) + 1;
    }
    expect(first.specialItems, rewards);
    for (final a in first.achievements) {
      expect(Achievements.all.any((d) => d.id == a.id), isTrue);
    }
    for (final x in first.pets) {
      expect(x.energy, energyBefore[x.id], reason: '歩数が増えていないので変わらない');
    }

    // 再起動して、同期・書き込みを重ねる
    for (var i = 0; i < 2; i++) {
      await closeDbContainer(c);
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      await c.read(gameActionsProvider).touchPet();
    }
    final again = store().snapshot;
    expect(again.achievements.map((a) => a.id).toSet(), ids, reason: '認定は増えない');
    expect(again.specialItems, first.specialItems, reason: 'ごほうびは二重に入らない');
    expect(again.islandItems, first.islandItems);
    expect(again.islandFinds.length, first.islandFinds.length);

    // その日に歩いた分は、ふつうに 1 回だけ入る
    final partner = again.pets.firstWhere((x) => x.isPartner);
    health.setSuccess(3000);
    await c.read(gameActionsProvider).sync(SyncReason.launch);
    await c.read(gameActionsProvider).sync(SyncReason.launch);
    final after = store().snapshot.pets.firstWhere((x) => x.id == partner.id);
    expect(after.energy - partner.energy, 3000);
  });
}
