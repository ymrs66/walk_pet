// Phase 1b の DB 構成の実機確認用（報告書61）。アプリ本体には含まれない。
//
// 使い方（Android エミュレーター・実機／iPhone）：
//   fvm flutter run -t tool/db_probe/db_probe_main.dart
// 1 回目：設定・ATTACH・ロールバックを確認し、書き込みの途中でプロセスを終了する。
// 2 回目：もう一度起動すると、途中の書き込みが元に戻っているかを確認して結果を表示する。
// 確認用のファイル（probe_*.db）だけを使い、アプリの保存データには触れない。
// 実機確認のためだけに、トランザクションの途中でプロセスを終了させる（テスト用の窓口を使う）
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/storage_locations.dart';

final _log = <String>[];

void _say(String s) {
  _log.add(s);
  debugPrint('[DbProbe] $s');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await _run();
  } catch (e, st) {
    _say('ERROR $e\n$st');
  }
  runApp(MaterialApp(
    home: Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: SelectableText(_log.join('\n'),
              style: const TextStyle(fontSize: 12)),
        ),
      ),
    ),
  ));
}

Future<void> _run() async {
  final real = await PlatformStorageLocations.resolve();
  _say('platform=${Platform.operatingSystem} ${Platform.operatingSystemVersion}');
  _say('game dir=${p.dirname(real.gameDbPath)}');
  _say('health dir=${p.dirname(real.healthDbPath)} backupExcluded=${real.healthBackupExcluded}');
  final loc = StorageLocations(
    gameDbPath: p.join(p.dirname(real.gameDbPath), 'probe_game.db'),
    healthDbPath: p.join(p.dirname(real.healthDbPath), 'probe_health.db'),
    healthBackupExcluded: real.healthBackupExcluded,
  );
  final marker = File(p.join(p.dirname(real.gameDbPath), 'probe_stage'));
  final stage = marker.existsSync() ? marker.readAsStringSync().trim() : '1';
  _say('stage=$stage');

  if (stage == '1') {
    for (final base in [loc.gameDbPath, loc.healthDbPath]) {
      for (final s in ['', ...StorageLocations.sidecarSuffixes]) {
        final f = File('$base$s');
        if (f.existsSync()) f.deleteSync();
      }
    }
    final db = await GameDatabase.open(databaseFactory, loc);
    await _describe(db);
    _say('healthStatus=${db.healthStatus}');

    // ロールバック
    try {
      await db.write('probe', (w) async {
        await w.txn.insert('inventory', {'item_id': 'x', 'count': 1});
        await w.txn.insert('health.step_days', {'local_date': 'x', 'steps': 1, 'status': 'open'});
        throw StateError('rollback');
      });
    } on StateError {
      _say('rollback: inventory=${await _count(db, 'inventory')} step_days=${await _count(db, 'health.step_days')} (expect 0/0)');
    }
    // コミット
    await db.write('probe', (w) async {
      await w.txn.insert('inventory', {'item_id': 'committed', 'count': 1});
      await w.txn.insert('health.step_days',
          {'local_date': 'committed', 'steps': 1, 'status': 'open'});
    });
    // 一意キー
    final ig = await db.write('probe', (w) async {
      final g = {'grant_id': 'g1', 'kind': 'reward', 'created_at': 'x'};
      return [await w.insertOrIgnore('grants', g), await w.insertOrIgnore('grants', g)];
    });
    _say('insertOrIgnore=${ig.value} (expect [true, false])');
    // 同時の書き込み
    await Future.wait(List.generate(5, (_) => db.write('inc', (w) async {
          final c = (await w.txn.query('inventory', where: "item_id = 'committed'")).first['count'] as int;
          await w.txn.update('inventory', {'count': c + 1}, where: "item_id = 'committed'");
        })));
    _say('concurrent: count=${(await db.reader.query('inventory', where: "item_id = 'committed'")).first['count']} (expect 6)');

    // 書き込みの途中でプロセスを終了する
    marker.writeAsStringSync('2');
    await db.rawDatabase.rawQuery('PRAGMA main.cache_size = 1');
    await db.rawDatabase.rawQuery('PRAGMA health.cache_size = 1');
    _say('killing the process inside a transaction...');
    await db.rawDatabase.transaction((txn) async {
      for (var i = 0; i < 300; i++) {
        await txn.insert('inventory', {'item_id': 'crash_$i' * 4, 'count': i});
        await txn.insert('health.step_days', {'local_date': 'crash_$i' * 4, 'steps': i, 'status': 'open'});
      }
      final j1 = File('${loc.gameDbPath}-journal').existsSync();
      final j2 = File('${loc.healthDbPath}-journal').existsSync();
      debugPrint('[DbProbe] journals before kill: game=$j1 health=$j2');
      exit(0);
    });
  } else {
    final j1 = File('${loc.gameDbPath}-journal').existsSync();
    final j2 = File('${loc.healthDbPath}-journal').existsSync();
    _say('journals at restart (hot): game=$j1 health=$j2');
    final db = await GameDatabase.open(databaseFactory, loc);
    await _describe(db);
    final inv = await _count(db, 'inventory');
    final days = await _count(db, 'health.step_days');
    _say('after kill: inventory=$inv step_days=$days (expect 1/1 = only committed rows)');
    _say(inv == 1 && days == 1 ? 'RESULT: PASS' : 'RESULT: FAIL');
    await db.close();
    marker.deleteSync();
    for (final base in [loc.gameDbPath, loc.healthDbPath]) {
      for (final s in ['', ...StorageLocations.sidecarSuffixes]) {
        final f = File('$base$s');
        if (f.existsSync()) f.deleteSync();
      }
    }
  }
}

Future<void> _describe(GameDatabase db) async {
  for (final s in ['main', 'health']) {
    final jm = (await db.reader.rawQuery('PRAGMA $s.journal_mode')).first.values.first;
    final sy = (await db.reader.rawQuery('PRAGMA $s.synchronous')).first.values.first;
    final uv = (await db.reader.rawQuery('PRAGMA $s.user_version')).first.values.first;
    _say('$s: journal_mode=$jm synchronous=$sy user_version=$uv');
  }
  final list = await db.reader.rawQuery('PRAGMA database_list');
  _say('database_list=${list.map((r) => r['name']).toList()}');
  final v = (await db.reader.rawQuery('SELECT sqlite_version() AS v')).first['v'];
  _say('sqlite_version=$v');
}

Future<int> _count(GameDatabase db, String t) async =>
    (await db.reader.rawQuery('SELECT COUNT(*) AS n FROM $t')).first['n'] as int;
