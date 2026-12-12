import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'transfer_file.dart';

/// DB ファイルの置き場所（Phase 1b、報告書61）。
///
/// - ゲーム用 DB（[gameDbPath]）：ペット・もちもの・付与記録など。歩数から計算した記録を含むので、
///   **OS のバックアップの対象外**（Phase 6a 案D）。
/// - 健康データ用 DB（[healthDbPath]）：日別の歩数・取得区間・累計・エネルギーの記録。
///   **OS のバックアップの対象外**のフォルダに置く。
/// - 引き継ぎ用のファイル（[transferPath]）：**これだけが OS のバックアップの対象**（`TransferFile`）。
class StorageLocations {
  const StorageLocations({
    required this.gameDbPath,
    required this.healthDbPath,
    required this.healthBackupExcluded,
    this.transferPath,
  });

  final String gameDbPath;
  final String healthDbPath;

  /// 健康データ用のフォルダが OS のバックアップの対象外になっているか。
  /// 対象外にできなかった（ネイティブの処理がない・失敗した）ときは false。
  final bool healthBackupExcluded;

  /// 引き継ぎ用のファイル。用意できなければ null（引き継ぎだけが使えない。ゲームは動く）
  final String? transferPath;

  static const gameDbFileName = 'walkpet.db';
  static const healthDbFileName = 'walkpet_health.db';

  /// SQLite が DB ファイルの横に作る補助ファイル（強制終了の後に残ることがある）
  static const sidecarSuffixes = ['-journal', '-wal', '-shm'];

  /// テスト用：1 つのフォルダの下に 2 つのファイルを置く
  factory StorageLocations.inDirectory(
    String dir, {
    bool healthBackupExcluded = true,
  }) => StorageLocations(
    gameDbPath: p.join(dir, gameDbFileName),
    healthDbPath: p.join(dir, 'no_backup', healthDbFileName),
    healthBackupExcluded: healthBackupExcluded,
    transferPath: p.join(dir, 'transfer', TransferFile.fileName),
  );
}

/// 健康データ用のフォルダを、バックアップの対象外として用意できなかった
class StorageUnavailable implements Exception {
  StorageUnavailable(this.message);
  final String message;
  @override
  String toString() => 'StorageUnavailable: $message';
}

/// 実機での置き場所を決める。
///
/// 健康データ用のフォルダはネイティブ側（`MainActivity.kt` / `AppDelegate.swift`）が用意する：
/// - Android：`Context.getNoBackupFilesDir()/health`（自動バックアップ・端末間の移行の対象外）
/// - iOS：`Application Support/HealthData`（`isExcludedFromBackup` を設定）
///
/// **バックアップの対象外にできたと確認できない場合は [StorageUnavailable] を投げる**
/// （健康データをバックアップされるフォルダに置くことはしない）。
class PlatformStorageLocations {
  static const channel = MethodChannel('com.ymdev.walk_pet/storage');

  static Future<StorageLocations> resolve() async {
    final dbDir = await getDatabasesPath();
    Map<String, Object?>? r;
    try {
      r = await channel.invokeMapMethod<String, Object?>('healthDataDirectory');
    } catch (e) {
      throw StorageUnavailable('健康データ用のフォルダを用意できません: $e');
    }
    final healthDir = r?['path'] as String?;
    if (healthDir == null || r?['backupExcluded'] != true) {
      throw StorageUnavailable('健康データ用のフォルダをバックアップの対象外にできません: $r');
    }
    String? transferDir;
    try {
      transferDir = await channel.invokeMethod<String>('transferDirectory');
    } catch (e) {
      debugPrint('[Storage] 引き継ぎ用のフォルダを用意できない: $e');
    }
    return StorageLocations(
      gameDbPath: p.join(dbDir, StorageLocations.gameDbFileName),
      healthDbPath: p.join(healthDir, StorageLocations.healthDbFileName),
      healthBackupExcluded: true,
      transferPath: transferDir == null
          ? null
          : p.join(transferDir, TransferFile.fileName),
    );
  }
}

/// iOS：ゲーム用 DB も OS のバックアップの対象外にする（報告書80・81・106）。
/// Android は `res/xml/data_extraction_rules.xml`・`backup_rules.xml` で同じことをする。
///
/// ゲーム用 DB には歩数から計算した値（育成エネルギー・探索ポイント・日付ごとの探索回数）がある。
/// 引き継ぎに要る物は `TransferFile` だけに入れる（案D。内部テスト版も正式版も同じ）。
/// ファイルを移したり消したりはしない（属性を付けるだけ）。
///
/// - **DB を開く前に、ゲーム用 DB のフォルダごと**対象外にする。SQLite の一時ファイル
///   （`-journal`）・復旧時の退避ファイル（`.recovery-*`）・開発用データ（`dev_sandbox/`）も
///   同じフォルダの下にできるため、まとめて対象外になる。
/// - **対象外にできたと確認できなければ [StorageUnavailable]**（そのフォルダに DB を置かない。
///   健康データ用のフォルダと同じ扱い。ログだけ出して保存を続けることはしない）。
/// - Android では何もしない。
class GameDataBackup {
  /// ネイティブ（`AppDelegate.swift`）に属性を付けてもらう。すべて付けられ、
  /// 付いていることを確かめられたときだけ true（存在しないパスは false）。
  static Future<bool> exclude(List<String> paths) async {
    if (!Platform.isIOS) return false;
    try {
      final ok = await PlatformStorageLocations.channel.invokeMethod<bool>(
        'excludeFromBackup',
        {'paths': paths},
      );
      return ok ?? false;
    } catch (e) {
      debugPrint('[GameDataBackup] バックアップの対象外にできない: $e');
      return false;
    }
  }

  /// iOS の保存先：ゲーム用 DB のフォルダを作り、バックアップの対象外にしてから返す。
  /// できなければ [StorageUnavailable] を投げる（起動処理が旧データ・復旧の画面に切り替える）。
  static Future<StorageLocations> requireGameDirExcluded(
    StorageLocations loc, {
    bool? isIOS,
    Future<bool> Function(List<String> paths)? excluder,
  }) async {
    if (!(isIOS ?? Platform.isIOS)) return loc;
    final dir = p.dirname(loc.gameDbPath);
    bool ok;
    try {
      await Directory(dir).create(recursive: true);
      ok = await (excluder ?? exclude)([dir]);
    } catch (e) {
      throw StorageUnavailable('ゲーム用 DB のフォルダを用意できません: $e');
    }
    if (!ok) {
      throw StorageUnavailable('ゲーム用 DB のフォルダをバックアップの対象外にできません');
    }
    return loc;
  }
}
