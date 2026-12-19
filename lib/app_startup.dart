import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'data/db/legacy_archive.dart';
import 'data/db/legacy_migrator.dart';
import 'data/db/storage_bootstrap.dart';
import 'data/db/storage_locations.dart';
import 'data/store/db_game_store.dart';
import 'data/store/game_store.dart';

/// 起動時の保存先の準備の結果
class StartupResult {
  const StartupResult({
    required this.mode,
    this.store,
    this.locations,
    this.reason = '',
    this.hasLegacyData = false,
    this.elapsed = Duration.zero,
  });

  final StorageMode mode;

  /// [StorageMode.database] のときの保存先
  final GameStore? store;

  /// DB の置き場所（決められなかったときは null）
  final StorageLocations? locations;
  final String reason;

  /// [StorageMode.recovery] のとき、移行した時点の旧データが残っているか
  final bool hasLegacyData;

  /// 準備にかかった時間（起動時間の計測用）
  final Duration elapsed;

  /// 復旧の画面で「移行した時点のデータで再開する」を出せるか
  bool get canRestartFromLegacy => locations != null;
}

/// 起動時に保存先を決める（Phase 1b 1b-4、報告書63 §4）。
///
/// 1. 健康データ用のフォルダ（バックアップの対象外）を用意する。用意できなければ DB を使わない：
///    まだ移行していなければ旧データで動き、移行済みなら復旧の画面（次回の起動・再試行で）。
/// 2. DB を開き、未移行なら旧データから移行する（[StorageBootstrap]）。
/// 3. DB で動く場合、画面用の状態を読めたことを確かめてから、旧データの健康データのキーを消し（H2）、
///    残りの旧データを、バックアップの対象外の控えへ移す（[LegacyArchive]、報告書 140）。
class AppStartup {
  static Future<StartupResult> run({
    required SharedPreferences prefs,
    required DatabaseFactory factory,
    required Future<StorageLocations> Function() locate,
  }) async {
    final sw = Stopwatch()..start();
    StorageLocations locations;
    try {
      locations = await locate();
    } catch (e) {
      debugPrint('[AppStartup] 保存先を用意できない: $e');
      final migrated = prefsSaysMigrated(prefs);
      return StartupResult(
        mode: migrated ? StorageMode.recovery : StorageMode.legacy,
        reason: '保存先を用意できない: $e',
        elapsed: sw.elapsed,
      );
    }

    final boot = await StorageBootstrap.start(
      factory: factory,
      locations: locations,
      prefs: prefs,
    );
    if (boot.mode != StorageMode.database) {
      return StartupResult(
        mode: boot.mode,
        locations: locations,
        reason: boot.reason,
        hasLegacyData: await LegacyArchive.at(locations).hasData(prefs),
        elapsed: sw.elapsed,
      );
    }

    try {
      final store = await DbGameStore.open(boot.db!);
      // 移行済みの DB を正常に読めた → 旧データに残る健康データ（累計・スナップショット・その控え）を消す
      await LegacyHealthKeys.erase(prefs);
      try {
        // 旧データを移す前に、移行ずみの印を必ず付ける（印がないまま DB を失うと、
        // 次の起動で「はじめて」と見なされ、黙って新しいゲームになるため）
        await LegacyMigrator.markMigrated(prefs);
        await LegacyArchive.at(locations).moveFrom(prefs);
      } catch (e) {
        debugPrint('[AppStartup] 旧データの控えを移せない（次の起動でやり直す）: $e');
      }
      return StartupResult(
        mode: StorageMode.database,
        store: store,
        locations: locations,
        reason: boot.reason,
        elapsed: sw.elapsed,
      );
    } catch (e) {
      debugPrint('[AppStartup] DB の内容を読めない: $e');
      await boot.db?.close();
      return StartupResult(
        mode: StorageMode.recovery,
        locations: locations,
        reason: 'DB の内容を読めない: $e',
        hasLegacyData: await LegacyArchive.at(locations).hasData(prefs),
        elapsed: sw.elapsed,
      );
    }
  }
}
