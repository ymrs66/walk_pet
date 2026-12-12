import 'package:sqflite/sqflite.dart';

import '../../domain/pets/growth.dart';
import '../../domain/pets/satiety.dart';
import 'growth_ops.dart';

/// 満腹度（Phase 4m）の DB 操作。すべてトランザクションの中で呼ぶ。
///
/// 保存するのは「その時の値」と「その時刻（UTC）」だけ。時間で減った分は、見るときに計算する
/// （[Satiety]）。書き込むのは、食べたとき・パートナーを替えたとき・はじめて数えるときだけ
class SatietyOps {
  static Map<String, Object?> _row(double value, DateTime at) => {
    'satiety': value,
    'satiety_at': at.toUtc().toIso8601String(),
  };

  /// まだ満腹度がないペット（アップデートした・新しく迎えた）に、はじめの値を入れる。
  /// 入れたら `satiety` が埋まるので、何度呼んでも 1 回だけ。入れた数を返す
  static Future<int> start(Transaction t, DateTime now) async {
    final rows = await t.query(
      'pets',
      columns: ['id', 'last_fed_at'],
      where: 'satiety IS NULL',
    );
    for (final r in rows) {
      final fed = DateTime.tryParse((r['last_fed_at'] as String?) ?? '');
      await t.update(
        'pets',
        _row(Satiety.migrated(fed, now), now),
        where: 'id = ?',
        whereArgs: [r['id']],
      );
    }
    return rows.length;
  }

  static Future<PetGrowth?> _pet(Transaction t, String petId) async {
    final rows = await t.query('pets', where: 'id = ?', whereArgs: [petId]);
    return rows.isEmpty ? null : GrowthOps.fromRow(rows.first, today: '');
  }

  /// 食べた：いまの値に [gain] を足す（たまごは変えない）
  static Future<void> eat(
    Transaction t,
    String petId,
    int gain,
    DateTime now,
  ) async {
    if (gain <= 0) return;
    final pet = await _pet(t, petId);
    if (pet == null || pet.stage == GrowthStage.egg) return;
    await t.update(
      'pets',
      _row(Satiety.after(Satiety.exactNow(pet, now), gain), now),
      where: 'id = ?',
      whereArgs: [petId],
    );
  }

  /// パートナーを替える**前に**：全員のいまの値を、いまの時刻で書きとめる
  /// （パートナーと住人では減り方がちがうので、替えたとたんに値が飛ばないように）
  static Future<void> keepAll(Transaction t, DateTime now) async {
    for (final r in await t.query('pets')) {
      final pet = GrowthOps.fromRow(r, today: '');
      if (pet.satiety == null) continue;
      final at = pet.satietyAt;
      await t.update(
        'pets',
        _row(
          Satiety.exactNow(pet, now),
          at != null && at.isAfter(now) ? at : now,
        ),
        where: 'id = ?',
        whereArgs: [pet.id],
      );
    }
  }
}
