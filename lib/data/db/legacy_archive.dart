import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../datasources/local_datasource.dart';
import 'legacy_migrator.dart';
import 'storage_locations.dart';

/// 公開版（1.x）の保存データの控え（報告書 140）。
///
/// 移行が終わったあとも、復旧の画面の「移行した時点のデータで再開する」のために残す。
/// 連続記録・その日に受け取った報酬など、歩いた日の分かる物を含むため、OS のバックアップに入る
/// SharedPreferences には残さず、**健康データ用のフォルダ（バックアップの対象外）**に置く。
/// 歩数そのもの（[LegacyKeys.healthKeys]）は、どこにも残さない。
class LegacyArchive {
  LegacyArchive(this.path);

  factory LegacyArchive.at(StorageLocations locations) =>
      LegacyArchive(p.join(p.dirname(locations.healthDbPath), fileName));

  final String path;
  static const fileName = 'legacy_v1.json';

  static bool _isLegacy(String k) =>
      LocalDatasource.gameDataKeys.contains(k) ||
      k.startsWith(LocalDatasource.corruptPrefix) ||
      (k.startsWith(LocalDatasource.legacyBackupPrefix) &&
          k != LocalDatasource.legacyBackupDoneKey);

  static bool _isHealth(String k) =>
      LegacyKeys.healthKeys.any((h) => k == h || k.endsWith('_$h'));

  /// SharedPreferences にある旧データを移す。**DB を正常に読めたあとにだけ呼ぶ。**
  ///
  /// 書く → 読み直して同じか確かめる → 元を消す、の順。どこで終了しても、どちらかには必ずある。
  /// 消している途中で終了したら、次の起動で残りを移す（先に移した物は残す）。
  /// 移せなければ例外を投げ、元は消さない（呼ぶ側はゲームを止めない。次の起動でやり直す）。
  Future<void> moveFrom(SharedPreferences prefs) async {
    final keys = prefs.getKeys().where(_isLegacy).toList();
    if (keys.isEmpty) return;
    final moving = {
      for (final k in keys)
        if (!_isHealth(k)) k: prefs.get(k),
    };
    if (moving.isNotEmpty) {
      // 両方にある物は SharedPreferences が新しい（いま移行した元のデータ）
      final text = jsonEncode({...?await read(), ...moving});
      final f = File(path);
      await f.parent.create(recursive: true);
      final tmp = File('$path.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(path);
      if (await f.readAsString() != text) {
        throw FileSystemException('旧データの控えを確かめられない', path);
      }
    }
    for (final k in keys) {
      await prefs.remove(k);
    }
  }

  /// 読む。ない・壊れているなら null
  Future<Map<String, Object?>?> read() async {
    try {
      final f = File(path);
      if (!await f.exists()) return null;
      final d = jsonDecode(await f.readAsString()) as Map<String, Object?>;
      return d.isEmpty ? null : d;
    } catch (e) {
      debugPrint('[LegacyArchive] 読めない: $e');
      return null;
    }
  }

  /// 復旧のために SharedPreferences へ戻す。ファイルは消さない（次の移行のあとで書き直す）
  Future<void> restoreTo(SharedPreferences prefs) async {
    final data = await read();
    if (data == null) return;
    for (final MapEntry(key: k, value: v) in data.entries) {
      if (!_isLegacy(k) || prefs.containsKey(k)) continue;
      switch (v) {
        case final String s:
          await prefs.setString(k, s);
        case final int n:
          await prefs.setInt(k, n);
        case final double n:
          await prefs.setDouble(k, n);
        case final bool b:
          await prefs.setBool(k, b);
        case final List<Object?> l:
          await prefs.setStringList(k, [for (final e in l) '$e']);
      }
    }
  }

  /// 旧データが、どちらかに残っているか（復旧の画面の文を変える）
  Future<bool> hasData(SharedPreferences prefs) async =>
      LocalDatasource.gameDataKeys.any(prefs.containsKey) ||
      await read() != null;

  /// データの初期化のとき
  Future<void> delete() async {
    for (final f in [File(path), File('$path.tmp')]) {
      if (await f.exists()) await f.delete();
    }
  }
}
