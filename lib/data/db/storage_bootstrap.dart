import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/clock.dart';
import '../datasources/local_datasource.dart';
import 'game_database.dart';
import 'legacy_archive.dart';
import 'legacy_migrator.dart';
import 'storage_locations.dart';
import 'transfer_file.dart';

/// 起動時にどの保存先を使うか（報告書63 §5）
enum StorageMode {
  /// 旧データ（SharedPreferences）で動く。まだ移行が成功していない場合だけ。
  /// 次回の起動で移行をやり直す。
  legacy,

  /// SQLite で動く（移行済み）
  database,

  /// 一度移行が成功したのに DB を使えない。**旧データへ自動で戻さない・初期値で上書きしない**。
  /// 復旧の案内（再試行など）を出す。
  recovery,
}

/// ゲーム用 DB の状態
enum DbProbe { missing, readable, unreadable }

class StorageDecision {
  const StorageDecision(this.mode, {required this.migrate, required this.reason});
  final StorageMode mode;

  /// [StorageMode.database] にする前に移行を行うか
  final bool migrate;
  final String reason;
}

/// 起動時の判断（純粋な関数。報告書63 §5 の表）
///
/// - 移行完了の正は DB の meta（[dbMigrated]）。
/// - SharedPreferences の印（[prefsSaysMigrated]）は補助：DB が読めない・ないときに、
///   「移行が成功したことがあるか」の判断に使う。
StorageDecision decideStorage({
  required DbProbe db,
  required bool dbMigrated,
  required bool prefsSaysMigrated,
}) {
  switch (db) {
    case DbProbe.readable:
      if (dbMigrated) {
        return const StorageDecision(StorageMode.database,
            migrate: false, reason: '移行済み');
      }
      if (prefsSaysMigrated) {
        // 移行に成功したはずなのに、DB が空（入れ替わった・初期化された）。
        // 旧データは古いので、黙って移行し直すと進み具合が巻き戻る。
        return const StorageDecision(StorageMode.recovery,
            migrate: false, reason: 'DB が移行前の状態だが、移行に成功した印がある');
      }
      return const StorageDecision(StorageMode.database,
          migrate: true, reason: '未移行 → 移行する');
    case DbProbe.missing:
      if (prefsSaysMigrated) {
        return const StorageDecision(StorageMode.recovery,
            migrate: false, reason: 'DB がないが、移行に成功した印がある');
      }
      return const StorageDecision(StorageMode.database,
          migrate: true, reason: '新規・未移行 → DB を作って移行する');
    case DbProbe.unreadable:
      if (prefsSaysMigrated) {
        return const StorageDecision(StorageMode.recovery,
            migrate: false, reason: '移行済みの DB が読めない');
      }
      return const StorageDecision(StorageMode.legacy,
          migrate: false, reason: '未移行で DB が読めない → 旧データで動き、次回やり直す');
  }
}

class BootstrapResult {
  const BootstrapResult(this.mode, {this.db, this.error, this.reason = ''});
  final StorageMode mode;

  /// [StorageMode.database] のときだけ開いた DB
  final GameDatabase? db;
  final Object? error;
  final String reason;
}

/// SharedPreferences の「移行に成功した」補助の印があるか
bool prefsSaysMigrated(SharedPreferences prefs) =>
    (prefs.get(LegacyKeys.schemaVersion) is int) &&
    (prefs.getInt(LegacyKeys.schemaVersion)! >= 2);

/// 起動時に DB を開き、必要なら移行する（起動処理は `AppStartup`）。
class StorageBootstrap {
  static Future<BootstrapResult> start({
    required DatabaseFactory factory,
    required StorageLocations locations,
    required SharedPreferences prefs,
  }) async {

    GameDatabase? db;
    DbProbe probe;
    var migrated = false;
    Object? openError;
    if (!await factory.databaseExists(locations.gameDbPath)) {
      probe = DbProbe.missing;
    } else {
      try {
        db = await GameDatabase.open(factory, locations);
        migrated = await db.isMigrated();
        probe = DbProbe.readable;
      } catch (e) {
        debugPrint('[StorageBootstrap] DB を開けない: $e');
        openError = e;
        probe = DbProbe.unreadable;
      }
    }

    // 新しい端末・復元した端末：ゲーム用 DB は引き継がれないので、引き継ぎ用のファイルから作る
    // （iOS は SharedPreferences だけが戻り、移行ずみの印があるので、下の判断より先に見る）
    final transferPath = locations.transferPath;
    if (transferPath != null &&
        (probe == DbProbe.missing || (probe == DbProbe.readable && !migrated))) {
      try {
        final data = await TransferFile(transferPath).read();
        if (data != null) {
          db ??= await GameDatabase.open(factory, locations);
          await TransferFile.import(db, data);
          await prefs.setInt(LegacyKeys.schemaVersion, 2);
          await prefs.setString(
              LegacyKeys.migratedAt, AppClock.now().toIso8601String());
          await prefs.setBool(TransferFile.noticeKey, true);
          // iOS は「案内ずみ」の印も戻る。新しい端末では歩数の許可をもう一度お願いする
          await LocalDatasource(prefs).setOnboardingCompleted(false);
          return BootstrapResult(StorageMode.database,
              db: db, reason: '引き継ぎ用のファイルから作った');
        }
      } catch (e) {
        // 取り込めない：ファイルは残し、新しいゲームで上書きしない（復旧の画面でやり直せる）
        debugPrint('[StorageBootstrap] 引き継げない: $e');
        await db?.close();
        return BootstrapResult(StorageMode.recovery,
            error: e, reason: '引き継ぎ用のファイルを取り込めない');
      }
    }

    final decision = decideStorage(
        db: probe, dbMigrated: migrated, prefsSaysMigrated: prefsSaysMigrated(prefs));
    debugPrint('[StorageBootstrap] ${decision.mode}: ${decision.reason}');

    if (decision.mode != StorageMode.database) {
      // DB のファイルは消さない（正常な DB・復旧に使えるデータを残す）
      await db?.close();
      return BootstrapResult(decision.mode,
          error: openError, reason: decision.reason);
    }

    try {
      db ??= await GameDatabase.open(factory, locations);
      if (decision.migrate) {
        await LegacyMigrator(db, prefs).migrate();
      }
      return BootstrapResult(StorageMode.database, db: db, reason: decision.reason);
    } catch (e) {
      // まだ移行が成功していない → 旧データで動く。旧データは消していない。
      // DB は移行前の状態（トランザクションがロールバックされている）なので、次回やり直せる。
      debugPrint('[StorageBootstrap] 移行に失敗 → 旧データで起動: $e');
      await db?.close();
      return BootstrapResult(StorageMode.legacy,
          error: e, reason: '移行に失敗 → 旧データで起動し、次回やり直す');
    }
  }

  /// 復旧の画面の「移行した時点のデータで再開する」（報告書63 M1。利用者が確認した場合だけ）。
  ///
  /// 今の DB のファイル（2 つとも・補助ファイルも）は**消さずに別名で残し**、移行の印を外す。
  /// 次に [start] を呼ぶと、旧データから移行し直す。旧データの控え（[LegacyArchive]）は、
  /// **最初に** SharedPreferences へ戻す（途中で終了しても、復旧の画面からやり直せる）。
  static Future<void> restartFromLegacy({
    required StorageLocations locations,
    required SharedPreferences prefs,
  }) async {
    await LegacyArchive.at(locations).restoreTo(prefs);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    for (final base in [locations.gameDbPath, locations.healthDbPath]) {
      for (final suffix in ['', ...StorageLocations.sidecarSuffixes]) {
        final f = File('$base$suffix');
        if (await f.exists()) await f.rename('$base.recovery-$stamp$suffix');
      }
    }
    // 残しておくと、次の起動で旧データではなくこちらから作ってしまう
    if (locations.transferPath case final path?) {
      await TransferFile(path).setAside(p.dirname(locations.gameDbPath));
    }
    await prefs.remove(LegacyKeys.schemaVersion);
    await prefs.remove(LegacyKeys.migratedAt);
  }
}
