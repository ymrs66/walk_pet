import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../core/clock.dart';
import 'db_schema.dart';
import 'storage_locations.dart';

/// DB の設定が想定と違う（WAL になっている等）。2 つのファイルにまたがる保存の
/// 「全部か無か」が保証できないため、使わない（報告書61 §3）。
class DbConfigurationError implements Exception {
  DbConfigurationError(this.message);
  final String message;
  @override
  String toString() => 'DbConfigurationError: $message';
}

/// テストで「ここで強制終了した」ことを再現するための例外
class SimulatedCrash implements Exception {
  SimulatedCrash(this.point);
  final String point;
  @override
  String toString() => 'SimulatedCrash($point)';
}

/// 健康データ用 DB を開いたときの状態
enum HealthDbStatus {
  /// 既存のものをそのまま使った
  reused,

  /// 新しく作った（新規インストール・移行前）
  created,

  /// ゲーム用 DB は移行済みなのに健康データ用 DB がなかった
  /// （バックアップから復元した端末・機種変更。健康データはバックアップの対象外のため）
  createdForExistingGame,

  /// 別のゲーム用 DB と組だった・読めなかった → 脇に置いて作り直した
  setAsideAndRecreated,
}

/// 1 回の書き込みの結果
class WriteResult<T> {
  const WriteResult(this.value, this.revision);
  final T value;

  /// 書き込み後のデータの版（書き込みのたびに 1 ずつ増える）。
  /// メモリ上のスナップショットを、古い結果で上書きしないために使う。
  final int revision;
}

/// トランザクションの中で使う書き込み用の窓口
class DbWriter {
  DbWriter._(this.txn, this.operation, this._crashHook);
  final Transaction txn;
  final String operation;
  final void Function(String point)? _crashHook;

  /// テスト用：ここで強制終了したことにする（[GameDatabase.debugCrashAt] と一致したとき）
  void checkpoint(String name) => _crashHook?.call('$operation:$name');

  /// `INSERT OR IGNORE`。実際に追加されたら true。
  ///
  /// 追加されたかどうかは、戻り値ではなく `changes()` で確かめる
  /// （Android は無視されたとき -1 を返す可能性があり、iOS・テスト環境は 0 を返すため。報告書57 §13.2）。
  Future<bool> insertOrIgnore(String table, Map<String, Object?> values) async {
    await txn.insert(table, values, conflictAlgorithm: ConflictAlgorithm.ignore);
    final r = await txn.rawQuery('SELECT changes() AS n');
    return (r.first['n'] as int) > 0;
  }
}

/// ゲーム用 DB（`walkpet.db`）に、健康データ用 DB（`walkpet_health.db`）を ATTACH して 1 つの接続で使う。
///
/// - 2 つのファイルにまたがる書き込みも、1 つのトランザクションで「全部か無か」になるよう、
///   両方を **rollback journal（`journal_mode = DELETE`）・`synchronous = FULL`** で使う。
///   WAL では複数ファイルにまたがる原子性が保証されないため、WAL になっていたら開くのをやめる。
/// - 書き込みは [write] だけを通す（sqflite がトランザクションを 1 つずつ実行する）。
class GameDatabase {
  GameDatabase._(this._db, this.locations, this.healthStatus, this.pairId);

  final Database _db;
  final StorageLocations locations;
  final HealthDbStatus healthStatus;
  final String pairId;

  int _lastRevision = 0;

  /// テスト用：この名前（`操作:地点`）の checkpoint で [SimulatedCrash] を投げる
  @visibleForTesting
  static String? debugCrashAt;

  /// 読み込み用（トランザクションの外）。書き込みには使わない。
  DatabaseExecutor get reader => _db;

  @visibleForTesting
  Database get rawDatabase => _db;

  /// 開く。ゲーム用 DB がなければ作る（作るかどうかの判断は [StorageBootstrap] が行う）。
  static Future<GameDatabase> open(
    DatabaseFactory factory,
    StorageLocations locations,
  ) async {
    await Directory(p.dirname(locations.healthDbPath)).create(recursive: true);
    var healthSetAside = false;
    final db = await factory.openDatabase(
      locations.gameDbPath,
      options: OpenDatabaseOptions(
        version: DbSchema.gameVersion,
        onConfigure: (db) async {
          healthSetAside = await _configure(db, locations);
        },
        onCreate: (db, version) async {
          for (final sql in [
            ...DbSchema.gameV1,
            ...DbSchema.gameV2,
            ...DbSchema.gameV3,
            ...DbSchema.gameV4,
            ...DbSchema.gameV5,
            ...DbSchema.gameV6,
            ...DbSchema.gameV7,
            ...DbSchema.gameV8,
            ...DbSchema.gameV9,
            ...DbSchema.gameV10,
            ...DbSchema.gameV11,
            ...DbSchema.gameV12,
            ...DbSchema.gameV13,
            ...DbSchema.gameV14,
            ...DbSchema.gameV15,
          ]) {
            await db.execute(sql);
          }
          await db.insert('meta', {
            'id': 1,
            'pair_id': newId(),
            'created_at': AppClock.now().toIso8601String(),
          });
          await db.insert('streak', {'id': 1});
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          // 1 つずつ順番に上げる（報告書26 §8）
          if (oldVersion < 2) {
            for (final sql in DbSchema.gameV2) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 3) {
            for (final sql in DbSchema.gameV3) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 4) {
            for (final sql in DbSchema.gameV4) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 5) {
            for (final sql in DbSchema.gameV5) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 6) {
            for (final sql in DbSchema.gameV6) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 7) {
            for (final sql in DbSchema.gameV7) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 8) {
            for (final sql in DbSchema.gameV8) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 9) {
            for (final sql in DbSchema.gameV9) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 10) {
            for (final sql in DbSchema.gameV10) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 11) {
            for (final sql in DbSchema.gameV11) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 12) {
            for (final sql in DbSchema.gameV12) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 13) {
            for (final sql in DbSchema.gameV13) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 14) {
            for (final sql in DbSchema.gameV14) {
              await db.execute(sql);
            }
          }
          if (oldVersion < 15) {
            for (final sql in DbSchema.gameV15) {
              await db.execute(sql);
            }
          }
        },
        onDowngrade: (db, oldVersion, newVersion) {
          // 新しい版のアプリが作った DB。消さずに開くのをやめる（復旧の案内へ）
          throw DbConfigurationError(
              'DB の版 $oldVersion はこのアプリ（$newVersion）より新しい');
        },
      ),
    );
    try {
      final pairId = (await db.query('meta', columns: ['pair_id']))
          .first['pair_id'] as String;
      var status = await _ensureHealthSchema(db, locations, pairId);
      if (healthSetAside && status != HealthDbStatus.reused) {
        status = HealthDbStatus.setAsideAndRecreated;
      }
      final gdb = GameDatabase._(db, locations, status, pairId);
      gdb._lastRevision = await gdb.revision();
      return gdb;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  /// 接続の設定と ATTACH。健康データ用 DB が壊れていて ATTACH できなければ、
  /// 脇に置いて新しいファイルで ATTACH し直す（戻り値 true）。ゲーム用 DB には触れない。
  @visibleForTesting
  static Future<bool> configureForTest(Database db, StorageLocations loc) =>
      _configure(db, loc);

  static Future<bool> _configure(Database db, StorageLocations loc) async {
    await db.rawQuery('PRAGMA journal_mode = DELETE');
    await db.rawQuery('PRAGMA synchronous = FULL');
    var setAside = false;
    // Android：戻るでアプリを閉じても処理が残っていると、開き直したときに前の接続
    // （健康データ用 DB を ATTACH 済み）がそのまま使われる。同じファイルならそのまま使う
    // （以前は「使用中」のエラーを壊れたとみなし、健康データ用 DB を脇に置いていた）
    final attached = (await db.rawQuery('PRAGMA database_list'))
        .where((r) => r['name'] == DbSchema.healthAlias)
        .firstOrNull;
    if (attached != null &&
        !p.equals(attached['file'] as String? ?? '', loc.healthDbPath)) {
      await db.execute('DETACH DATABASE ${DbSchema.healthAlias}');
    }
    try {
      if (attached == null ||
          !p.equals(attached['file'] as String? ?? '', loc.healthDbPath)) {
        await db.execute(
            'ATTACH DATABASE ? AS ${DbSchema.healthAlias}', [loc.healthDbPath]);
      }
      // ATTACH は中身を読まないので、ここで読んで壊れていないか確かめる
      await db.rawQuery(
          'SELECT COUNT(*) FROM ${DbSchema.healthAlias}.sqlite_master');
    } on DatabaseException catch (e) {
      // 壊れている・データベースではない、のときだけ脇に置く。それ以外（使用中など）は
      // 健康データを守るため、脇に置かずに開くのをやめる（復旧の案内へ）
      if (!_isCorrupt(e)) rethrow;
      debugPrint('[GameDatabase] 健康データ用 DB が壊れている → 脇に置く: $e');
      await _detachIfAttached(db);
      await _renameHealthFiles(loc);
      await db.execute(
          'ATTACH DATABASE ? AS ${DbSchema.healthAlias}', [loc.healthDbPath]);
      setAside = true;
    }
    await db.rawQuery('PRAGMA ${DbSchema.healthAlias}.journal_mode = DELETE');
    await db.rawQuery('PRAGMA ${DbSchema.healthAlias}.synchronous = FULL');
    // 健康データを消したとき、ファイルの中の空いた場所も 0 で上書きする
    await db.rawQuery('PRAGMA ${DbSchema.healthAlias}.secure_delete = ON');
    await verifyConfiguration(db);
    return setAside;
  }

  /// SQLITE_CORRUPT（11）・SQLITE_NOTADB（26）
  static bool _isCorrupt(DatabaseException e) {
    final code = e.getResultCode();
    if (code == 11 || code == 26) return true;
    final s = e.toString().toLowerCase();
    return s.contains('not a database') || s.contains('malformed');
  }

  static Future<void> _detachIfAttached(Database db) async {
    final list = await db.rawQuery('PRAGMA database_list');
    if (list.any((r) => r['name'] == DbSchema.healthAlias)) {
      await db.execute('DETACH DATABASE ${DbSchema.healthAlias}');
    }
  }

  /// 2 つのファイルにまたがるトランザクションの原子性に必要な設定かを確かめる
  static Future<void> verifyConfiguration(DatabaseExecutor db) async {
    for (final schema in ['main', DbSchema.healthAlias]) {
      final jm = (await db.rawQuery('PRAGMA $schema.journal_mode'))
          .first
          .values
          .first
          .toString()
          .toLowerCase();
      if (jm != 'delete') {
        throw DbConfigurationError('$schema の journal_mode が $jm（delete が必要）');
      }
      final sync =
          (await db.rawQuery('PRAGMA $schema.synchronous')).first.values.first;
      if (sync != 2) {
        throw DbConfigurationError('$schema の synchronous が $sync（FULL=2 が必要）');
      }
    }
  }

  /// 健康データ用 DB のテーブルを用意し、ゲーム用 DB と組になっているか確かめる
  static Future<HealthDbStatus> _ensureHealthSchema(
    Database db,
    StorageLocations loc,
    String pairId,
  ) async {
    const h = DbSchema.healthAlias;
    try {
      var version = (await db.rawQuery('PRAGMA $h.user_version'))
          .first
          .values
          .first as int;
      if (version > DbSchema.healthVersion) {
        throw DbConfigurationError('健康データ用 DB の版 $version が新しすぎる');
      }
      if (version == 1) {
        // 版 1 → 2：列を足すだけ（記録はそのまま。組の確認は下で行う）
        await db.transaction((txn) async {
          for (final sql in DbSchema.healthV2) {
            await txn.execute(sql);
          }
          await txn.execute('PRAGMA $h.user_version = 2');
        });
        version = 2;
      }
      if (version == DbSchema.healthVersion) {
        final rows = await db.rawQuery('SELECT pair_id FROM $h.health_meta');
        if (rows.isNotEmpty && rows.first['pair_id'] == pairId) {
          return HealthDbStatus.reused;
        }
        debugPrint('[GameDatabase] 健康データ用 DB が別のゲームデータと組 → 脇に置いて作り直す');
      } else if (version == 0) {
        return await _createHealthSchema(db, pairId);
      }
    } on DbConfigurationError {
      rethrow;
    } catch (e) {
      // 健康データ用 DB が壊れている。ゲームデータには触れずに、健康データ用だけ作り直す
      // （日別の歩数はヘルスケアから取り直せる範囲で再取得される）
      debugPrint('[GameDatabase] 健康データ用 DB が読めない: $e');
    }
    await _setAsideHealthDb(db, loc);
    await _createHealthSchema(db, pairId);
    return HealthDbStatus.setAsideAndRecreated;
  }

  static Future<HealthDbStatus> _createHealthSchema(
      Database db, String pairId) async {
    final meta = (await db.query('meta')).first;
    final migrated = meta['migration_state'] == 'done';
    final today = dateString(AppClock.now());
    // 移行済みのゲームデータに対して健康データ用 DB を作り直す場合（復元・機種変更）は、
    // ゲームデータに反映済みの日（ledger_synced_through）の翌日から台帳を始める。
    // それより前の日をもう一度数えないため（報告書61 §5）。
    final syncedThrough = meta['ledger_synced_through'] as String?;
    final start = (migrated && syncedThrough != null)
        ? nextDate(syncedThrough)
        : today;
    await db.transaction((txn) async {
      for (final sql in [...DbSchema.healthV1, ...DbSchema.healthV2]) {
        await txn.execute(sql);
      }
      await txn.insert('${DbSchema.healthAlias}.health_meta', {
        'id': 1,
        'pair_id': pairId,
        'created_at': AppClock.now().toIso8601String(),
        'ledger_start_date': start,
        'reset_reason': migrated ? 'restored_without_health' : null,
      });
      await txn.execute(
          'PRAGMA ${DbSchema.healthAlias}.user_version = ${DbSchema.healthVersion}');
    });
    return migrated
        ? HealthDbStatus.createdForExistingGame
        : HealthDbStatus.created;
  }

  /// 健康データ用 DB を切り離し、補助ファイルごと別名に変えて残す（消さない）。
  static Future<void> _setAsideHealthDb(Database db, StorageLocations loc) async {
    await db.execute('DETACH DATABASE ${DbSchema.healthAlias}');
    await _renameHealthFiles(loc);
    await _configure(db, loc);
  }

  static Future<void> _renameHealthFiles(StorageLocations loc) async {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    for (final suffix in ['', ...StorageLocations.sidecarSuffixes]) {
      final f = File('${loc.healthDbPath}$suffix');
      if (await f.exists()) {
        await f.rename('${loc.healthDbPath}.setaside-$stamp$suffix');
      }
    }
  }

  /// 書き込む。[body] の中の処理はすべて 1 つのトランザクションになる。
  ///
  /// - [body] が例外を投げたら、2 つのファイルとも何も変わらない。
  /// - 書き込みごとにデータの版（revision）を 1 増やす。
  Future<WriteResult<T>> write<T>(
    String operation,
    Future<T> Function(DbWriter w) body,
  ) async {
    return _db.transaction((txn) async {
      final w = DbWriter._(txn, operation, _crashHook);
      final value = await body(w);
      w.checkpoint('beforeCommit');
      await txn.rawUpdate('UPDATE meta SET revision = revision + 1 WHERE id = 1');
      final rev = (await txn.rawQuery('SELECT revision FROM meta WHERE id = 1'))
          .first['revision'] as int;
      return WriteResult(value, rev);
    }).then((r) {
      if (r.revision > _lastRevision) _lastRevision = r.revision;
      return r;
    });
  }

  /// 読む（書き込まない）。[body] は 1 つのトランザクションの中で実行するので、
  /// 途中で別の書き込みが割り込まない（読んだ値どうしが食い違わない）。データの版も一緒に返す。
  Future<WriteResult<T>> read<T>(Future<T> Function(Transaction t) body) {
    return _db.transaction((txn) async {
      final value = await body(txn);
      final rev = (await txn.rawQuery('SELECT revision FROM meta WHERE id = 1'))
          .first['revision'] as int;
      return WriteResult(value, rev);
    });
  }

  static void _crashHook(String point) {
    if (debugCrashAt == point) throw SimulatedCrash(point);
  }

  /// 今のデータの版
  Future<int> revision() async =>
      (await _db.rawQuery('SELECT revision FROM meta WHERE id = 1'))
          .first['revision'] as int;

  /// 移行が完了しているか（移行完了の正はこの DB の meta）
  Future<bool> isMigrated() async =>
      (await _db.query('meta', columns: ['migration_state'])).first['migration_state'] ==
      'done';

  Future<void> close() => _db.close();

  // ---------------------------------------------------------------------------
  // データのリセットと、健康データの完全な削除（報告書63 §6）

  /// ゲームデータのリセット（設定の「データをリセット」）。
  ///
  /// - ペット・もちもの・付与記録・連続記録を初期状態に戻し、台帳を今日から数え直す
  ///   （Phase 1a の「データをリセット」と同じ結果）。
  /// - 移行完了の印は残す → 旧データ（SharedPreferences）から復元されることはない。
  /// - 広告の履歴は残す（リセットで広告の上限が戻らないように。Phase 1a と同じ）。
  Future<WriteResult<void>> resetGameData({
    required Map<String, Object?> defaultPetRow,
  }) {
    final today = dateString(AppClock.now());
    return write('resetGameData', (w) async {
      for (final t in DbSchema.gameDataTables) {
        await w.txn.delete(t);
      }
      await w.txn.insert('pets', defaultPetRow);
      await w.txn.insert('streak', {'id': 1});
      const h = DbSchema.healthAlias;
      for (final t in ['step_days', 'step_windows', 'energy_grants']) {
        await w.txn.delete('$h.$t');
      }
      await w.txn.update('$h.health_meta', {
        'legacy_lifetime_steps': 0,
        'ledger_start_date': today,
        'reset_reason': 'game_reset',
      });
      await w.txn.update('meta', {
        'ledger_synced_through': null,
        // 付与記録を消したので、おみやげの表示済みの位置も最初から
        'souvenir_seen_rowid': null,
        'island_points': 0,
        'daily_rule_from': today,
        'dream_settled_at': null,
      });
    });
  }

  /// 健康データ用 DB の古い控え（壊れていて脇に置いたもの `.setaside-*`、
  /// 復旧の画面で残したもの `.recovery-*`。補助ファイルも）を消す。
  static Future<void> deleteOldHealthCopies(StorageLocations locations) async {
    final dir = Directory(p.dirname(locations.healthDbPath));
    if (!await dir.exists()) return;
    final base = p.basename(locations.healthDbPath);
    await for (final e in dir.list()) {
      final name = p.basename(e.path);
      if (e is File &&
          (name.startsWith('$base.setaside-') ||
              name.startsWith('$base.recovery-'))) {
        await e.delete();
      }
    }
  }

  /// 健康データの完全な削除（プライバシーのための削除）。
  ///
  /// 健康データ用 DB のファイルと補助ファイルを削除して作り直す（行の削除だけでは
  /// ファイルの空き領域に残ることがあるため）。ゲームデータには触れない。
  /// 旧データ（SharedPreferences）の健康データのキーは [LegacyHealthKeys.erase] で消す。
  Future<void> eraseHealthData() async {
    final today = dateString(AppClock.now());
    // 今日の歩数をもうペットに反映していたら、台帳は明日から始める（Phase 2a）。
    // 今日から数え直すと、今日の歩数が育成エネルギーに二重に入るため
    // （削除の後に歩いた今日の残りは数えない。報告書73）
    final synced = (await _db.query('meta', columns: ['ledger_synced_through']))
        .first['ledger_synced_through'] as String?;
    final start =
        (synced != null && synced.compareTo(today) >= 0) ? nextDate(today) : today;
    await _db.execute('DETACH DATABASE ${DbSchema.healthAlias}');
    for (final suffix in ['', ...StorageLocations.sidecarSuffixes]) {
      final f = File('${locations.healthDbPath}$suffix');
      if (await f.exists()) await f.delete();
    }
    await deleteOldHealthCopies(locations);
    await _configure(_db, locations);
    await _createHealthSchema(_db, pairId);
    await write('eraseHealthData', (w) async {
      await w.txn.update('${DbSchema.healthAlias}.health_meta',
          {'ledger_start_date': start, 'reset_reason': 'erased'});
      await w.txn.update('meta', {'ledger_synced_through': null});
    });
  }

  // ---------------------------------------------------------------------------

  /// 重複しにくい ID（ペアの ID・広告の視聴ごとの ID など）
  static String newId() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
  }

  /// yyyy-MM-dd（端末のタイムゾーン）
  static String dateString(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// 翌日（yyyy-MM-dd）。夏時間でも日付だけで計算する（時刻の足し算をしない）
  static String nextDate(String date) {
    final d = DateTime.parse(date);
    return dateString(DateTime(d.year, d.month, d.day + 1));
  }
}

/// 古い書き込みの結果でメモリ上の値を上書きしないための門番。
///
/// 書き込みの結果（[WriteResult.revision]）が、いま表示している版より新しいときだけ受け入れる。
class SnapshotRevisionGate {
  int _current = -1;
  int get current => _current;

  /// 受け入れてよければ true（版を進める）。
  ///
  /// [allowSame]：同じ版の読み直し（日付が変わって「今日」の値が変わった場合など）も受け入れる。
  bool accept(int revision, {bool allowSame = false}) {
    if (revision < _current || (revision == _current && !allowSame)) return false;
    _current = revision;
    return true;
  }
}
