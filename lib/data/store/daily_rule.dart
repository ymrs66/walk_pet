import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../../domain/services/walk_streak.dart';
import '../db/db_schema.dart';
import '../db/game_database.dart';

/// 「当日に確認した歩数だけを反映する」決まり（Phase 6-5、報告書121・122）への切り替え。
///
/// 保存データを開いたとき（**どの同期よりも先**）に 1 回だけ行う：
/// - 新しい決まりを始める日（`meta.daily_rule_from`）を決める
/// - その前の日までの連続記録・おやすみ券を、いまの値のまま確定する
///   （過去の日を新しい決まりで判定し直さない・旧版で最後に開いた日からの空白で途切れさせない）
///
/// 歩数の台帳・エネルギー・付与記録・探索の結果・最長記録には触れない。
class DailyRule {
  static const _h = DbSchema.healthAlias;

  static Future<bool> started(DatabaseExecutor t) async =>
      (await t.query(
        'meta',
        columns: ['daily_rule_from'],
      )).first['daily_rule_from'] !=
      null;

  static Future<void> start(Transaction t, DateTime now) async {
    final meta = (await t.query('meta')).first;
    if (meta['daily_rule_from'] != null) return;
    final seen = meta['max_seen_date'] as String?;
    var from = GameDatabase.dateString(now);
    // 端末の時刻が戻っているとき：もう見た日より前から始めない
    if (seen != null && seen.compareTo(from) > 0) from = seen;
    await t.update('meta', {'daily_rule_from': from});

    final row = (await t.query('streak')).firstOrNull;
    final anchorDate = row?['anchor_date'] as String?;
    if (row == null) return;
    if (anchorDate == null) {
      // まだ台帳で数えていない（新しいデータ・旧版からの移行の直後）：今の連続記録を引き継ぐ
      final a = WalkStreakAnchor.fromLegacy(
        currentStreak: row['current_streak'] as int,
        lastSuccessDate: row['last_success_date'] as String,
        today: from,
      );
      await t.update('streak', {
        'anchor_date': a.date,
        'anchor_streak': a.streak,
        'anchor_run_start': a.runStart,
        'best_streak': math.max(
          row['best_streak'] as int,
          row['current_streak'] as int,
        ),
      });
      return;
    }
    final tickets = row['rest_tickets'] as int;
    if (anchorDate.compareTo(from) >= 0) {
      await t.update('streak', {'anchor_tickets': tickets});
      return;
    }

    final rows = await t.query(
      '$_h.step_days',
      columns: ['local_date', 'max_steps', 'steps', 'status'],
      where: 'local_date > ? AND local_date < ?',
      whereArgs: [anchorDate, from],
      orderBy: 'local_date',
    );
    // 旧版で最後に判定した日。記録だけして判定の前に終わった日があれば、その日まで
    var last = seen ?? from;
    final lastRow = rows.isEmpty ? null : rows.last['local_date'] as String;
    if (lastRow != null && lastRow.compareTo(last) > 0) last = lastRow;
    final old = WalkStreak.computeBeforeDailyRule(
      anchor: WalkStreakAnchor(
        date: anchorDate,
        streak: row['anchor_streak'] as int,
        runStart: row['anchor_run_start'] as String?,
      ),
      days: {
        for (final d in rows)
          d['local_date'] as String: WalkDay(
            maxSteps: d['max_steps'] as int,
            hasValue: d['steps'] != null && d['status'] != 'no_data',
          ),
      },
      ledgerStart:
          (await t.query('$_h.health_meta')).first['ledger_start_date']
              as String,
      today: last,
    );

    // 保存されている値が正。きょうの分は、きょうの同期でもう一度数えるので除く
    final lastSuccess = row['last_success_date'] as String;
    final current = row['current_streak'] as int;
    final countedToday = current > 0 && lastSuccess.compareTo(from) >= 0;
    var streak = countedToday ? current - 1 : current;
    var keep = tickets;
    if (old.streak > streak) streak = old.streak;
    if (old.streak == streak) {
      keep = countedToday ? old.tickets : math.max(tickets, old.tickets);
    } else if (countedToday &&
        current % const WalkStreakConfig().ticketEvery == 0) {
      keep = math.max(0, tickets - 1);
    }
    final yesterday = addDays(from, -1);
    await t.update('streak', {
      'anchor_date': yesterday,
      'anchor_streak': streak,
      'anchor_run_start': streak == 0
          ? null
          : old.streak == streak && old.runStart != null
          ? old.runStart
          : addDays(
              lastSuccess.isEmpty ? yesterday : lastSuccess,
              -(math.max(current, streak) - 1),
            ),
      'anchor_tickets': keep,
    });
  }
}
