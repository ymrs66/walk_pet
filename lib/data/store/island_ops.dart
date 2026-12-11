import 'package:sqflite/sqflite.dart';

import '../../domain/island/island.dart';
import '../db/db_schema.dart';

/// あしあと島（Phase 3 簡易版）の DB 操作。すべてトランザクションの中で呼ぶ。
///
/// ■ 探索ポイント（報告書 77 §3）
/// - 島全体で 1 つ（`meta.island_points`、ゲーム用 DB＝バックアップの対象）。
/// - 育成エネルギーの記録（`energy_grants`）のうち **実際に歩いた分（measured）だけ**を、
///   ペットに反映するのと同じトランザクションで足す（`applied` の印を共有 → 二重に足さない）。
///   旧データの累計（legacy）・移行の補填（compensation）・開発用（bonus）は足さない。
/// - ペットを迎える・パートナーを替えても変わらない（ペットではなく島に付く）。
class IslandOps {
  static const _h = DbSchema.healthAlias;

  /// まだ反映していない記録（[petId] を指定すればそのペットの分だけ）のうち、歩いた分を島に足す。
  /// 記録に `applied = 1` を付ける**前に**呼ぶ。
  static Future<void> accrueUnapplied(
    Transaction t,
    String nowIso, {
    String? petId,
  }) async {
    final r = await t.rawQuery(
      'SELECT COALESCE(SUM(amount), 0) AS n FROM $_h.energy_grants '
      "WHERE applied = 0 AND source = 'measured'"
      '${petId == null ? '' : ' AND pet_id = ?'}',
      [?petId],
    );
    await addPoints(t, r.first['n'] as int, nowIso);
  }

  /// 探索ポイントを足し、届いたエリアを開く（演出はまだ＝ seen 0）
  static Future<void> addPoints(Transaction t, int n, String nowIso) async {
    if (n <= 0) return;
    await t.rawUpdate('UPDATE meta SET island_points = island_points + ?', [n]);
    await unlockReached(t, nowIso);
  }

  /// 今のポイントで届いているエリアを開く。開いたエリアは消さない
  static Future<void> unlockReached(Transaction t, String nowIso) async {
    final s = await read(t);
    for (final id in IslandRules.newlyUnlocked(s.points, s.unlocked)) {
      await unlock(t, id, nowIso);
    }
  }

  static Future<void> unlock(Transaction t, String areaId, String nowIso) =>
      t.rawInsert(
        'INSERT OR IGNORE INTO island_areas (area_id, unlocked_at, seen) '
        'VALUES (?, ?, 0)',
        [areaId, nowIso],
      );

  static Future<IslandState> read(DatabaseExecutor t) async {
    final meta = await t.query('meta', columns: ['island_points']);
    final rows = await t.query('island_areas', orderBy: 'unlocked_at, rowid');
    final known = {for (final a in IslandCatalog.areas) a.id};
    return IslandState(
      points: meta.isEmpty ? 0 : meta.first['island_points'] as int,
      unlocked: {
        for (final a in IslandCatalog.areas)
          if (a.points == 0) a.id,
        // カタログから消したエリアの行が残っていても表示しない（行は消さない）
        for (final r in rows)
          if (known.contains(r['area_id'])) r['area_id'] as String,
      },
      unseen: [
        for (final r in rows)
          if (r['seen'] == 0 && known.contains(r['area_id']))
            r['area_id'] as String,
      ],
    );
  }

  static Future<void> markSeen(Transaction t) =>
      t.rawUpdate('UPDATE island_areas SET seen = 1 WHERE seen = 0');
}
