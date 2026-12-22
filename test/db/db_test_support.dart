import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:walk_pet/data/db/db_schema.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/storage_locations.dart';

/// テスト用の SQLite（パソコン上で動く ffi 版）。同じ isolate で動かす。
DatabaseFactory get testDbFactory {
  sqfliteFfiInit();
  return databaseFactoryFfiNoIsolate;
}

/// テストごとの一時フォルダに DB の置き場所を用意する（テストの後に消す）
Future<StorageLocations> tempLocations() async {
  final dir = await Directory.systemTemp.createTemp('walkpet_db_');
  addTearDown(() async {
    GameDatabase.debugCrashAt = null;
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });
  return StorageLocations.inDirectory(dir.path);
}

/// 1b-5（歩数台帳）の「増えた分だけ足す」規則（報告書57 §5.3）を、移行の確認用に最小限で再現する。
/// 本番のコードではない（台帳の本体は 1b-5 で実装する）。
Future<void> applyFetchedStepsForTest(
    GameDatabase db, String date, int steps) async {
  const h = DbSchema.healthAlias;
  await db.write('testLedger', (w) async {
    final rows = await w.txn
        .query('$h.step_days', where: 'local_date = ?', whereArgs: [date]);
    final counted = rows.isEmpty ? 0 : rows.first['counted_steps'] as int;
    final maxSteps = rows.isEmpty ? 0 : rows.first['max_steps'] as int;
    final delta = steps > counted ? steps - counted : 0;
    final row = {
      'local_date': date,
      'steps': steps,
      'max_steps': steps > maxSteps ? steps : maxSteps,
      'counted_steps': counted + delta,
      'energy_applied': counted + delta,
      'status': 'open',
    };
    if (rows.isEmpty) {
      await w.txn.insert('$h.step_days', row);
    } else {
      await w.txn.update('$h.step_days', row,
          where: 'local_date = ?', whereArgs: [date]);
    }
    if (delta > 0) {
      await w.txn.insert('$h.energy_grants', {
        'pet_id': 'pet_001',
        'local_date': date,
        'source': 'measured',
        'amount': delta,
        'created_at': date,
      });
    }
  });
}

/// 今日より前の日の合計（旧データから引き継いだ累計＋台帳で数えた歩数のうち今日以外）
Future<int> pastDaysTotal(GameDatabase db, String today) async {
  const h = DbSchema.healthAlias;
  final r = await db.reader.rawQuery('''
SELECT (SELECT legacy_lifetime_steps FROM $h.health_meta)
     + (SELECT COALESCE(SUM(counted_steps), 0) FROM $h.step_days WHERE local_date < ?) AS n''',
      [today]);
  return r.first['n'] as int;
}

/// 台帳の 1 日分（なければ null）
Future<Map<String, Object?>?> stepDay(GameDatabase db, String date) async {
  final rows = await db.reader.query('${DbSchema.healthAlias}.step_days',
      where: 'local_date = ?', whereArgs: [date]);
  return rows.isEmpty ? null : rows.first;
}

/// 版 15（Ver.2.1・ゆめのちから、思い出の品）で足した表と列を消す。前の版の DB を作るテスト用
Future<void> dropGameV15(DatabaseExecutor raw) async {
  await raw.execute('DROP TABLE collectibles');
  for (final c in ['form', 'from', 'until', 'left', 'miss']) {
    await raw.execute('ALTER TABLE pets DROP COLUMN dream_$c');
  }
  await raw.execute('ALTER TABLE island_finds DROP COLUMN treasure_id');
  await raw.execute('ALTER TABLE meta DROP COLUMN dream_settled_at');
  await raw.execute('ALTER TABLE meta DROP COLUMN collection_from');
}

/// 版 14（Ver.2.1・たまごのお世話）で足した列を消す（その後の版 15 の分も先に消す）。前の版の DB を作るテスト用
Future<void> dropGameV14(DatabaseExecutor raw) async {
  await dropGameV15(raw);
  await raw.execute('ALTER TABLE pets DROP COLUMN warm_date');
}

/// 版 13（Ver.2.1・ごはんで少し育つ）で足した列を消す（その後の版 14 の分も先に消す）。前の版の DB を作るテスト用。
/// このあと `PRAGMA user_version` を前の版に戻す
Future<void> dropGameV13(DatabaseExecutor raw) async {
  await dropGameV14(raw);
  await raw.execute('ALTER TABLE pets DROP COLUMN food_growth_date');
  await raw.execute('ALTER TABLE pets DROP COLUMN food_growth_today');
}

/// 版 12（Phase 6-5・当日確認方式）で足した列と表を消す（その後の版 13 の分も先に消す）。
/// 前の版の DB を作るテスト用。このあと `PRAGMA user_version` を前の版に戻す
Future<void> dropGameV12(DatabaseExecutor raw) async {
  await dropGameV13(raw);
  await raw.execute('ALTER TABLE meta DROP COLUMN daily_rule_from');
  await raw.execute('ALTER TABLE streak DROP COLUMN anchor_tickets');
  await raw.execute('DROP TABLE rest_days');
}
