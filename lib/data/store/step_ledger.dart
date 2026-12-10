import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../db/db_schema.dart';
import '../db/game_database.dart';

/// 歩数を取得する区間（その日の 0 時〜翌日の 0 時。UTC で記録する）
typedef StepWindow = ({DateTime start, DateTime end});

/// 端末のタイムゾーンでの、その日の 0 時（テストで夏時間を再現するために差し替えられる）
typedef LocalMidnight = DateTime Function(int year, int month, int day);

DateTime _localMidnight(int y, int m, int d) => DateTime(y, m, d);

/// 取り直しの予定（1 日分）
typedef BackfillItem = ({String date, StepWindow window});

/// 日別の歩数台帳（Phase 1b 1b-5、報告書57 §5・64 §4.2）。
///
/// - 実際の歩数（`steps`・`max_steps`）、累計に入れた分（`counted_steps`）、
///   育成用エネルギーに入れた分（`energy_applied`・`energy_grants`）を分けて持つ。
/// - 取得に失敗した日は `steps = NULL`（0 歩と区別する）。前に取れた値があれば残す。
/// - 同じ日を取り直して増えていれば、**増えた分だけ**足す（減っても減らさない）。
/// - 育成のルールは変えない（エネルギーは記録だけ。成長は食べ物の EXP）。
class StepLedger {
  static const _h = DbSchema.healthAlias;

  /// 1 回の同期で取得する日数の上限（今日を含む。Q3）
  static const maxDaysPerSync = 31;

  /// 過去の日は、その日が終わってから 7 日以上たって取得できたら確定する
  /// （直近 7 日間は、遅れて同期される歩数＝腕時計などを取り直して反映する）
  static const settleAfter = Duration(days: 7);

  /// 取得できている直近の日を取り直す間隔（毎回すべての日を取得しない）
  static const refetchInterval = Duration(hours: 6);

  /// 取得に失敗し続ける日をあきらめる条件（回数と、何日前か）
  static const giveUpAttempts = 10;
  static const giveUpAgeDays = 7;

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
  /// - その日に記録した区間があればそれを使う（最初に取得したときに決まる）。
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
    if (saved.isNotEmpty) {
      return (
        start: DateTime.parse(saved.first['start_utc'] as String).toLocal(),
        end: DateTime.parse(saved.first['end_utc'] as String).toLocal(),
      );
    }
    var w = naturalWindow(date, localMidnight: localMidnight);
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
  /// 台帳を始めた日より前の日は記録しない（Q2）。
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
      var status = hasValue ? row['status'] as String : 'failed';
      if (!hasValue &&
          date != today &&
          fetchCount >= giveUpAttempts &&
          _daysBetween(date, today) > giveUpAgeDays) {
        status = 'frozen'; // あきらめる（取得できなかった日として残す）
      }
      final values = {
        'status': status,
        'fetch_count': fetchCount,
        'last_fetched_at': nowIso,
        if (status == 'frozen') 'frozen_at': nowIso,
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
    final settled =
        date != today &&
        !now.isBefore(naturalWindow(date).end.add(settleAfter));
    final values = {
      'steps': steps,
      'max_steps': maxSteps,
      'counted_steps': counted + delta,
      'energy_applied': applied + delta,
      'status': settled ? 'frozen' : 'open',
      'fetch_count': fetchCount,
      'last_fetched_at': nowIso,
      'utc_offset_min': offset,
      if (settled) 'frozen_at': nowIso,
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
      'INSERT OR IGNORE INTO $_h.step_windows (local_date, start_utc, end_utc) VALUES (?, ?, ?)',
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

  /// 取り直す日を決める（今日は含まない。今日は先に取得する）。
  ///
  /// - まだ取得していない日（新しい日から順）→ 取得に失敗した日・まだ確定していない日
  ///   （前回の取得が古い順）。1 回に `maxDaysPerSync - 1` 日まで。
  /// - まだ確定していない日（直近 7 日間）のうち、取得できている日は
  ///   前回の取得から [refetchInterval] たったものだけ。
  /// - 上限を超えた日は次の同期で続きから取る（永久に飛ばさない）。
  static Future<List<BackfillItem>> plan(
    DatabaseExecutor t,
    DateTime now,
  ) async {
    final today = GameDatabase.dateString(now);
    final hmeta = (await t.query('$_h.health_meta')).first;
    final start = hmeta['ledger_start_date'] as String?;
    if (start == null || start.compareTo(today) >= 0) return const [];
    final rows = await t.query(
      '$_h.step_days',
      where: 'local_date >= ? AND local_date < ?',
      whereArgs: [start, today],
    );
    final byDate = {for (final r in rows) r['local_date'] as String: r};

    final missing = <String>[];
    final retry = <(String, String)>[];
    // 新しい日から古い日へ（台帳を始めた日まで）
    var d = _prevDate(today);
    while (d.compareTo(start) >= 0) {
      final r = byDate[d];
      if (r == null) {
        missing.add(d);
      } else if (r['status'] != 'frozen') {
        final last = (r['last_fetched_at'] as String?) ?? '';
        // 取得できている日は、前回の取得から一定時間たった日だけ取り直す。
        // 取得に失敗した日は毎回取り直す。
        final recent =
            r['steps'] != null &&
            last.isNotEmpty &&
            now.difference(DateTime.parse(last)) < refetchInterval;
        if (!recent) retry.add((d, last));
      }
      d = _prevDate(d);
    }
    retry.sort((a, b) => a.$2.compareTo(b.$2));
    final dates = [
      ...missing,
      ...retry.map((e) => e.$1),
    ].take(maxDaysPerSync - 1).toList();
    return [
      for (final date in dates) (date: date, window: await windowFor(t, date)),
    ];
  }

  static String _prevDate(String date) {
    final d = DateTime.parse(date);
    return GameDatabase.dateString(DateTime(d.year, d.month, d.day - 1));
  }

  static int _daysBetween(String a, String b) =>
      (DateTime.parse(b).difference(DateTime.parse(a)).inHours / 24).round();
}
