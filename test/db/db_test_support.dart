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
