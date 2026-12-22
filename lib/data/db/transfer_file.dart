import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../core/clock.dart';
import '../../domain/collection/collection.dart';
import '../../domain/island/island.dart';
import '../../domain/pets/growth.dart';
import 'db_schema.dart';
import 'game_database.dart';

/// 歩数から増えた数を、おおまかな値にする（引き継ぎ用のファイルに、細かい数字を残さないため）。
///
/// いまの段階から次の段階までを 10 に分け、**切り捨てる**（引き継いでも増えない・段階は下がらない）。
/// ファイルには歩数と同じ単位の値を書かず、**「どの段階の、10 のうちいくつ」だけ**を書く（報告書 140）。
/// たまごの進みは、1 日の歩数に近い値になり得るため、書かない。ほかの段階も同じ理由で、
/// 3,000 歩より細かくは書かない（[minStep]。育てやすい種族は 10 段階でも細かくなるため）。
class CoarseProgress {
  static const parts = 10;
  static const minStep = 3000;

  /// 育成エネルギー → 段階 × 10 ＋ 進み（0〜9）。ひかりは、★ の数だけ 10 ずつ増える
  static int growthLevel(int energy, GrowthConfig config) {
    if (energy >= config.light) {
      return GrowthStage.light.index * parts +
          (energy - config.light) ~/ (config.starEvery ~/ parts);
    }
    final s = config.byEnergy(energy);
    if (s == GrowthStage.egg) return 0;
    final from = config.threshold(s);
    final step =
        (config.threshold(GrowthStage.values[s.index + 1]) - from) ~/ parts;
    final every = (minStep / step).ceil();
    return s.index * parts + (energy - from) ~/ step ~/ every * every;
  }

  static int energyOf(int level, GrowthConfig config) {
    final light = GrowthStage.light.index * parts;
    if (level >= light) {
      return config.light + (level - light) * (config.starEvery ~/ parts);
    }
    final s = GrowthStage.values[level ~/ parts];
    final from = config.threshold(s);
    final step =
        (config.threshold(GrowthStage.values[s.index + 1]) - from) ~/ parts;
    return from + level % parts * step;
  }

  /// 島の探索ポイント → エリアの番号 × 10 ＋ 進み
  static int islandLevel(int points) {
    final marks = _islandMarks();
    final i = marks.lastIndexWhere((m) => points >= m);
    if (i == marks.length - 1) return i * parts;
    return i * parts +
        (points - marks[i]) ~/ ((marks[i + 1] - marks[i]) ~/ parts);
  }

  static int islandPointsOf(int level) {
    final marks = _islandMarks();
    final i = level ~/ parts;
    if (i >= marks.length - 1) return marks.last;
    return marks[i] + level % parts * ((marks[i + 1] - marks[i]) ~/ parts);
  }

  static List<int> _islandMarks() =>
      [for (final a in IslandCatalog.areas) a.points]..sort();
}

/// このアプリより新しい版が作ったファイル（消さずに、更新を待つ）
class TransferTooNew implements Exception {
  @override
  String toString() => 'TransferTooNew: 引き継ぎファイルがこのアプリより新しい';
}

/// 機種変更の引き継ぎ用のファイル（Phase 6a 案D、報告書 104・106）。
///
/// **OS のバックアップに入るのは、このファイルだけ**。ゲーム用 DB・健康データ用 DB は入れない。
/// - 入れる物は [build] に書いた物だけ（足すときは報告書 106 の表も直す）
/// - 入れない物：歩数・日ごとの記録・連続記録・おやすみ券・合計歩数・探索や達成の日付・広告の履歴
/// - 書くのはアプリを離れるとき。別名で書いてから置き換えるので、途中のファイルは残らない
/// - 読むのは、ゲーム用 DB がない（新しい端末）ときだけ（[StorageBootstrap]）
class TransferFile {
  TransferFile(this.path);

  final String path;

  static const fileName = 'walkpet_transfer.json';

  /// 1：TestFlight 18〜24（歩数と同じ単位の値・ペットを迎えた日時が入っていた）
  /// 2：段階と進みだけ（報告書 140）。進みの目もりは [GrowthConfig.slow]（全種族）
  /// 3：進みの目もりが種族ごと（報告書 150）。1・2 も読める。**しきい値を変えたら番号を上げる**
  static const format = 3;
  static const migratedFrom = 'transfer';

  /// 復元した直後のお知らせを 1 回だけ出す印（SharedPreferences）
  static const noticeKey = 'transfer_restored_notice';

  static const _petColumns = [
    'id', 'species_id', 'nickname', 'growth_stage', 'branch', 'stage_seen', //
    'affinity', 'form', 'form_until', 'last_fed_at', 'is_partner',
    'satiety', 'satiety_at', 'free_since',
    'bond_max', // 「最高の相棒」の演出を新しい端末でくり返さない（日付は入れない）
    'dream_left', 'dream_miss', // ゆめのちから（Ver.2.1。0〜15 の回数だけ）
  ];

  /// 思い出の品（Ver.2.1）で引き継ぐ列。はじめて手に入れた日（歩いた日が分かる）は入れない
  static const _collectColumns = [
    'item_id', 'kind', 'count', 'pet_id', 'pet_name', 'species_id', //
    'form', 'area_id',
  ];
  static const _itemTables = ['inventory', 'island_items', 'special_items'];

  /// DB から、引き継ぐ物だけを取り出す。まだ引き継げる状態でなければ null
  static Future<Map<String, Object?>?> build(DatabaseExecutor t) async {
    final meta = (await t.query('meta')).first;
    final pets = await t.query('pets', orderBy: 'created_at, id');
    if (meta['migration_state'] != 'done' ||
        pets.isEmpty ||
        pets.any((r) => r['growth_stage'] == null)) {
      return null;
    }
    final items = <String, Map<String, int>>{};
    for (final table in _itemTables) {
      items[table] = {
        for (final r in await t.query(table, orderBy: 'item_id'))
          if ((r['count'] as int) > 0)
            r['item_id'] as String: r['count'] as int,
      };
    }
    void add(String table, String? id, int n) {
      if (id != null) items[table]![id] = (items[table]![id] ?? 0) + n;
    }

    // まだ受け取っていない島のおみやげは、受け取ったことにして入れる（日付は残さない）
    for (final r in await t.query(
      'island_finds',
      where: 'claimed_at IS NULL',
    )) {
      if (r['found'] != 0) {
        add('island_items', r['material_id'] as String, r['count'] as int);
      }
      add('special_items', r['gift_item'] as String?, 1);
    }
    // 思い出の品（まだ受け取っていないたからものも、受け取ったことにして入れる）
    final collected = <String, Map<String, Object?>>{
      for (final r in await t.query('collectibles', orderBy: 'item_id'))
        r['item_id'] as String: {for (final c in _collectColumns) c: r[c]},
    };
    for (final r in await t.query(
      'island_finds',
      where: 'claimed_at IS NULL AND treasure_id IS NOT NULL',
      orderBy: 'local_date, slot',
    )) {
      final kind = CollectKind.treasure.name;
      final key = '$kind:${r['treasure_id']}';
      final have = collected[key];
      if (have != null) {
        have['count'] = (have['count'] as int) + 1;
        continue;
      }
      collected[key] = {
        'item_id': key,
        'kind': kind,
        'count': 1,
        'pet_id': r['pet_id'],
        'pet_name': r['pet_name'],
        'species_id': r['species_id'],
        'form': Collection.treasure(r['treasure_id'] as String)?.form,
        'area_id': r['area_id'],
      };
    }
    // 使いはじめたばかりで、まだ 1 歩も効いていないどうぐだけ 1 個に戻す。
    // 少しでも効いた物は戻さない（保存と復元をくり返して、効果を何度も得られないように）
    for (final r in await t.query(
      'item_boosts',
      where: 'ended_at IS NULL AND used = 0',
    )) {
      add('special_items', r['item_id'] as String, 1);
    }
    final synced = meta['ledger_synced_through'] as String?;
    final health = await t.query('${DbSchema.healthAlias}.health_meta');
    return {
      'format': format,
      // この日からの歩数を数える（それより前は、もうペットに反映済み）
      'count_from': synced != null
          ? GameDatabase.nextDate(synced)
          : health.firstOrNull?['ledger_start_date'],
      'pets': [
        for (final r in pets)
          {
            for (final c in _petColumns) c: r[c],
            'growth': CoarseProgress.growthLevel(
              r['energy'] as int,
              GrowthConfig.of(r['species_id'] as String),
            ),
          },
      ],
      ...items,
      'discoveries': [
        for (final r in await t.query('discoveries', orderBy: 'key')) r['key'],
      ],
      'achievements': {
        for (final r in await t.query('achievements', orderBy: 'id'))
          r['id'] as String: r['reward_item'],
      },
      'collectibles': collected.values.toList(),
      'island': CoarseProgress.islandLevel(meta['island_points'] as int),
      'areas': [
        for (final r in await t.query('island_areas', orderBy: 'area_id'))
          r['area_id'],
      ],
    };
  }

  String? _written;
  Future<void> _queue = Future.value();

  /// いまの DB から書き出す。中身が前と同じなら何もしない。失敗してもゲームは止めない
  Future<void> export(GameDatabase db) =>
      _queue = _queue.then((_) => _export(db));

  Future<void> _export(GameDatabase db) async {
    try {
      final data = (await db.read(build)).value;
      if (data == null) return;
      final text = jsonEncode(data);
      final f = File(path);
      if (text == _written && await f.exists()) return;
      await f.parent.create(recursive: true);
      final tmp = File('$path.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(path);
      _written = text;
    } catch (e) {
      debugPrint('[TransferFile] 書き出せない: $e');
    }
  }

  /// 読む。ない・壊れているなら null。新しすぎる版は [TransferTooNew]
  Future<Map<String, Object?>?> read() async {
    final f = File(path);
    if (!await f.exists()) return null;
    try {
      final d = jsonDecode(await f.readAsString()) as Map<String, Object?>;
      if ((d['format'] as int) > format) throw TransferTooNew();
      final pets = d['pets'] as List;
      if (d['format'] as int >= 2) {
        for (final r in pets.cast<Map<String, Object?>>()) {
          r['energy'] = CoarseProgress.energyOf(
            r['growth'] as int,
            d['format'] == 2
                ? GrowthConfig.slow
                : GrowthConfig.of(r['species_id'] as String),
          );
        }
        d['island_points'] = CoarseProgress.islandPointsOf(d['island'] as int);
      }
      if (pets.isEmpty) return null;
      for (final r in pets.cast<Map<String, Object?>>()) {
        GrowthStage.values.byName(r['growth_stage'] as String);
        if ((r['energy'] as int) < 0 || (r['affinity'] as int) < 0) return null;
      }
      return d;
    } on TransferTooNew {
      rethrow;
    } catch (e) {
      debugPrint('[TransferFile] 読めない: $e');
      return null;
    }
  }

  /// 使わないと決めたファイルを、バックアップされないフォルダ（[dir]）へ移す（消さない）
  Future<void> setAside(String dir) async {
    final f = File(path);
    if (!await f.exists()) return;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    await f.copy(p.join(dir, '$fileName.recovery-$stamp'));
    await f.delete();
  }

  /// まだ何も入っていない DB に取り込む。全体で 1 つのトランザクション
  static Future<void> import(GameDatabase db, Map<String, Object?> d) async {
    final now = AppClock.now();
    final nowIso = now.toIso8601String();
    final today = GameDatabase.dateString(now);
    await db.write('importTransfer', (w) async {
      final t = w.txn;
      for (final table in [...DbSchema.gameDataTables, 'ad_events']) {
        await t.delete(table);
      }
      for (final (i, r)
          in (d['pets'] as List).cast<Map<String, Object?>>().indexed) {
        final stage = GrowthStage.values.byName(r['growth_stage'] as String);
        await t.insert('pets', {
          for (final c in _petColumns) c: r[c],
          'energy': r['energy'],
          // 迎えた日時は引き継がない。並び順だけを保つ
          'created_at':
              r['created_at'] ??
              now.add(Duration(milliseconds: i)).toIso8601String(),
          'stage': GrowthRules.toLegacyStage(stage),
          'updated_at': nowIso,
        });
      }
      w.checkpoint('pets');
      for (final table in _itemTables) {
        for (final e in (d[table] as Map<String, Object?>).entries) {
          await t.insert(table, {'item_id': e.key, 'count': e.value});
        }
      }
      for (final key in d['discoveries'] as List) {
        await t.insert('discoveries', {'key': key, 'first_at': nowIso});
      }
      for (final e in (d['achievements'] as Map<String, Object?>).entries) {
        await t.insert('achievements', {
          'id': e.key,
          'achieved_at': '', // 達成した日は引き継がない（画面でも日付を出さない）
          'reward_item': e.value,
          'seen': 1,
        });
      }
      // 思い出の品（前の版が作ったファイルにはない。その分は、達成からあとで登録する）
      for (final r in (d['collectibles'] as List? ?? const [])) {
        if (r is! Map || r['item_id'] is! String || r['kind'] is! String) {
          continue;
        }
        final n = r['count'];
        await t.insert('collectibles', {
          for (final c in _collectColumns) c: r[c],
          'count': n is int && n >= 1 ? n : 1,
          'source': CollectRecord.transfer,
          'seen': 1,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final id in d['areas'] as List) {
        await t.insert('island_areas', {
          'area_id': id,
          'unlocked_at': nowIso,
          'seen': 1,
          'notified': 1,
        });
      }
      await t.insert('streak', {'id': 1});
      // 歩数の台帳：引き継いだ日の翌日から（二重に数えない）。日付がおかしければ明日まで
      final tomorrow = GameDatabase.nextDate(today);
      var from = d['count_from'] as String? ?? today;
      if (from.compareTo(tomorrow) > 0) from = tomorrow;
      await t.update('${DbSchema.healthAlias}.health_meta', {
        'ledger_start_date': from,
        'legacy_lifetime_steps': 0,
        'reset_reason': 'restored_without_health',
      });
      await t.update('meta', {
        'migration_state': 'done',
        'migrated_from': migratedFrom,
        'migrated_at': nowIso,
        'max_seen_date': today,
        'island_points': d['island_points'],
      });
    });
  }
}
