import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../db/db_schema.dart';
import '../db/game_database.dart';

/// 歩数を取得する区間（その日の 0 時〜翌日の 0 時。UTC で記録する）
typedef StepWindow = ({DateTime start, DateTime end});

/// 端末のタイムゾーンでの、その日の 0 時（テストで夏時間を再現するために差し替えられる）
typedef LocalMidnight = DateTime Function(int year, int month, int day);

DateTime _localMidnight(int y, int m, int d) => DateTime(y, m, d);

/// 日別の歩数台帳（Phase 1b 1b-5、報告書57 §5・64 §4.2）。
///
/// - 実際の歩数（`steps`・`max_steps`）、累計に入れた分（`counted_steps`）、
///   育成用エネルギーに入れた分（`energy_applied`・`energy_grants`）を分けて持つ。
/// - 取得に失敗した日は `steps = NULL`（0 歩と区別する）。前に取れた値があれば残す。
/// - 値を入れるのは**その日のうちだけ**（Phase 6-5）。過去の日はさかのぼって取得しない。
/// - 同じ日を取り直して増えていれば、**増えた分だけ**足す（減っても減らさない）。
/// - 育成のルールは変えない（エネルギーは記録だけ。成長は食べ物の EXP）。
class StepLedger {
  static const _h = DbSchema.healthAlias;

  /// その日の自然な区間（端末の今のタイムゾーンで 0 時〜翌日 0 時）。
  /// 時刻を足さずに日付から作るので、夏時間で 23・25 時間の日もそのまま。
  static StepWindow naturalWindow(String date, {LocalMidnight? localMidnight}) {
    final m = localMidnight ?? _localMidnight;
    final d = DateTime.parse(date);
    return (
      start: m(d.year, d.month, d.day),
      end: m(d.year, d.month, d.day + 1),
    );
  }

  /// 取得する区間。
  ///
  /// - その日に記録した区間があれば、その始まりを使う（最初に取得したときに決まる）。
  /// - なければ自然な区間を、前後の日の記録した区間と**重ならないように**縮める
  ///   （タイムゾーンが変わったとき、同じ時間を 2 日に数えない）。
  static Future<StepWindow> windowFor(
    DatabaseExecutor t,
    String date, {
    LocalMidnight? localMidnight,
  }) async {
    final saved = await t.query(
      '$_h.step_windows',
      where: 'local_date = ?',
      whereArgs: [date],
    );
    var w = naturalWindow(date, localMidnight: localMidnight);
    if (saved.isNotEmpty) {
      final end = DateTime.parse(saved.first['end_utc'] as String).toLocal();
      // 西へ移動して同じ日が長くなったら、その日の終わりまで延ばす（始まりは変えない）
      return (
        start: DateTime.parse(saved.first['start_utc'] as String).toLocal(),
        end: w.end.isAfter(end) ? w.end : end,
      );
    }
    final prev = await t.query(
      '$_h.step_windows',
      where: 'local_date < ?',
      whereArgs: [date],
      orderBy: 'local_date DESC',
      limit: 1,
    );
    if (prev.isNotEmpty) {
      final prevEnd = DateTime.parse(prev.first['end_utc'] as String);
      if (prevEnd.isAfter(w.start)) w = (start: prevEnd.toLocal(), end: w.end);
    }
    final next = await t.query(
      '$_h.step_windows',
      where: 'local_date > ?',
      whereArgs: [date],
      orderBy: 'local_date ASC',
      limit: 1,
    );
    if (next.isNotEmpty) {
      final nextStart = DateTime.parse(next.first['start_utc'] as String);
      if (nextStart.isBefore(w.end)) {
        w = (start: w.start, end: nextStart.toLocal());
      }
    }
    if (!w.end.isAfter(w.start)) w = (start: w.start, end: w.start);
    return w;
  }

  /// 1 日分の取得結果を記録する。[steps] が null なら取得失敗。
  ///
  /// - 台帳を始めた日より前の日は記録しない（Q2）。
  /// - 過ぎた日に歩数は入れない（当日に確認した分だけ）。取得失敗の印だけは、取得のとちゅうで
  ///   日付が変わったときのために受け付ける。
  static Future<void> record(
    DbWriter w,
    String date,
    int? steps, {
    required DateTime now,
    required StepWindow window,
  }) async {
    final t = w.txn;
    final hmeta = (await t.query('$_h.health_meta')).first;
    final start = hmeta['ledger_start_date'] as String?;
    if (start != null && date.compareTo(start) < 0) return;
    final today = GameDatabase.dateString(now);
    if (date.compareTo(today) > 0) return; // 未来の日付（端末の時刻が戻った後の古い結果など）
    if (steps != null && date != today) return; // 当日に確認した歩数ではない

    final rows = await t.query(
      '$_h.step_days',
      where: 'local_date = ?',
      whereArgs: [date],
    );
    final row = rows.isEmpty ? null : rows.first;
    final nowIso = now.toIso8601String();
    final offset = now.timeZoneOffset.inMinutes;
    final fetchCount = ((row?['fetch_count'] as int?) ?? 0) + 1;

    if (steps == null) {
      // 取得失敗：前に取れた値があれば残す（0 で上書きしない）
      final hasValue = row != null && row['steps'] != null;
      final values = {
        'status': hasValue ? row['status'] as String : 'failed',
        'fetch_count': fetchCount,
        'last_fetched_at': nowIso,
      };
      if (row == null) {
        await t.insert('$_h.step_days', {
          'local_date': date,
          'steps': null,
          ...values,
        });
      } else {
        await t.update(
          '$_h.step_days',
          values,
          where: 'local_date = ?',
          whereArgs: [date],
        );
      }
      return;
    }

    final counted = (row?['counted_steps'] as int?) ?? 0;
    final applied = (row?['energy_applied'] as int?) ?? 0;
    final maxSteps = math.max((row?['max_steps'] as int?) ?? 0, steps);
    final delta = math.max(0, steps - counted);
    final values = {
      'steps': steps,
      'max_steps': maxSteps,
      'counted_steps': counted + delta,
      'energy_applied': applied + delta,
      'status': 'open',
      'fetch_count': fetchCount,
      'last_fetched_at': nowIso,
      'utc_offset_min': offset,
    };
    if (row == null) {
      await t.insert('$_h.step_days', {'local_date': date, ...values});
    } else {
      await t.update(
        '$_h.step_days',
        values,
        where: 'local_date = ?',
        whereArgs: [date],
      );
    }
    await t.rawInsert(
      'INSERT INTO $_h.step_windows (local_date, start_utc, end_utc) VALUES (?, ?, ?) '
      'ON CONFLICT(local_date) DO UPDATE SET end_utc = MAX(end_utc, excluded.end_utc)',
      [
        date,
        window.start.toUtc().toIso8601String(),
        window.end.toUtc().toIso8601String(),
      ],
    );
    w.checkpoint('stepDay');
    if (delta > 0) {
      final pet = await t.query(
        'pets',
        columns: ['id'],
        where: 'is_partner = 1',
        orderBy: 'created_at',
        limit: 1,
      );
      await t.insert('$_h.energy_grants', {
        'pet_id': pet.isEmpty ? 'pet_001' : pet.first['id'],
        'local_date': date,
        'source': 'measured',
        'amount': delta,
        'created_at': nowIso,
      });
    }
    // 反映済みの日（バックアップから戻したときに、二重に数えないための目印。日付だけ）
    final meta = (await t.query(
      'meta',
      columns: ['ledger_synced_through'],
    )).first;
    final through = meta['ledger_synced_through'] as String?;
    if (through == null || through.compareTo(date) < 0) {
      await t.update('meta', {'ledger_synced_through': date});
    }
  }
}
