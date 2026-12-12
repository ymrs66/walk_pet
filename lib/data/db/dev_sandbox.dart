import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../core/clock.dart';
import '../../core/config/build_flags.dart';
import '../models/pet.dart';
import '../store/db_game_store.dart';
import 'game_database.dart';
import 'game_db_reader.dart';
import 'storage_locations.dart';

/// 開発用のデータ（Phase 2a の開発メニュー）。**デバッグビルドと内部テスト版だけ**。
///
/// ふだんの保存データ（`walkpet.db`）とは別のファイル（`dev_sandbox/` の下）で動かす。
/// 仮想の歩数・段階の変更・なかよし度の変更は、ここでだけ行う。
/// ヘルスケア・Health Connect には何も書き込まない（読むだけ）。
class DevSandbox {
  /// 開発用データで動いているか（アプリの一番上がこれを見て保存先を替える）
  static final active = ValueNotifier<bool>(false);

  static StorageLocations locationsFor(StorageLocations normal) =>
      StorageLocations.inDirectory(
        p.join(p.dirname(normal.gameDbPath), 'dev_sandbox'),
      );

  /// 開発用データを開く（なければ作る：たまごから始める）
  static Future<DbGameStore> open(
    DatabaseFactory factory,
    StorageLocations normal,
  ) async {
    if (!BuildFlags.devTools) {
      throw StateError('開発用データはデバッグビルド・内部テスト版だけ');
    }
    final db = await GameDatabase.open(factory, locationsFor(normal));
    if (!await db.isMigrated()) {
      final now = AppClock.now();
      final nowIso = now.toIso8601String();
      await db.write('devSandboxInit', (w) async {
        await w.txn.delete('pets');
        await w.txn.insert(
          'pets',
          GameDbReader.petRow(Pet.defaultPet, now: nowIso, fresh: true),
        );
        await w.txn.update('meta', {
          'migration_state': 'done',
          'migrated_from': 'dev_sandbox',
          'migrated_at': nowIso,
          'max_seen_date': GameDatabase.dateString(now),
        });
      });
    }
    return DbGameStore.open(db, devData: true);
  }
}
