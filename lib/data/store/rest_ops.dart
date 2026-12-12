import 'package:sqflite/sqflite.dart';

import '../../domain/pets/appetite.dart';
import '../../domain/pets/personality.dart';
import 'growth_ops.dart';

/// 寝起き・満腹のときの食べかた（Phase 4o）の DB 操作。すべてトランザクションの中で呼ぶ
class RestOps {
  static Future<void> _set(
    Transaction t,
    String petId,
    Map<String, Object?> values,
  ) => t.update('pets', values, where: 'id = ?', whereArgs: [petId]);

  static String _utc(DateTime d) => d.toUtc().toIso8601String();

  /// ごはん・おくりもの・進化など：目をさまして、しばらく起きている。寝起きの不機嫌もなおる
  static Future<void> cheerUp(Transaction t, String petId, DateTime now) =>
      _set(t, petId, {'awake_at': _utc(now), 'woke_at': null});

  /// なでて起こした。なでた回数は 0 から数えなおす（寝起きとなですぎを二重に数えない）
  static Future<void> wake(Transaction t, String petId, DateTime now) =>
      _set(t, petId, {
        'awake_at': _utc(now),
        'woke_at': _utc(now),
        'pat_streak': 0,
        'pat_at': null,
      });

  /// ごはんを出す。断るかどうかを決めて、回数を残す。**食べ物を減らすのと同じトランザクションで呼ぶ**
  static Future<FeedResult> offer(
    Transaction t,
    String petId,
    DateTime now, {
    Personality? personality,
  }) async {
    final rows = await t.query('pets', where: 'id = ?', whereArgs: [petId]);
    if (rows.isEmpty) return FeedResult.unavailable;
    final o = Appetite.offer(
      GrowthOps.fromRow(rows.first, today: ''),
      now,
      personality: personality,
    );
    if (o.save case final s?) {
      await _set(t, petId, {'full_tries': s.tries, 'full_at': _utc(s.at)});
    }
    await cheerUp(t, petId, now);
    return o.result;
  }
}
