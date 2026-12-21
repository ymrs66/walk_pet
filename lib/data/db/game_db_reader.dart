import 'package:sqflite/sqflite.dart';

import '../models/pet.dart';
import '../models/streak_state.dart';
import 'db_schema.dart';

/// ゲーム用・健康データ用 DB から、今のアプリのモデルの形で読む（Phase 1b）。
///
/// [DatabaseExecutor] を受け取るので、トランザクションの中（移行の検証）でも外でも使える。
class GameDbReader {
  static const _h = DbSchema.healthAlias;

  /// パートナーのペット。いなければ null
  /// パートナー（[petId] を渡したら、その子。いなければ null。ほかの子で代わりにしない）
  static Future<Pet?> readPet(DatabaseExecutor db, {String? petId}) async {
    final rows = petId == null
        ? await db.query('pets', where: 'is_partner = 1', orderBy: 'created_at', limit: 1)
        : await db.query('pets', where: 'id = ?', whereArgs: [petId], limit: 1);
    if (rows.isEmpty) return null;
    final r = rows.first;
    return Pet(
      id: r['id'] as String,
      name: r['nickname'] as String,
      exp: r['exp'] as int,
      stage: PetStage.values.byName(r['stage'] as String),
      form: PetForm.values.byName(r['form'] as String),
      formUntilDate: r['form_until'] as String?,
    );
  }

  static Future<DateTime?> readLastFedAt(DatabaseExecutor db) async {
    final rows = await db.query('pets',
        columns: ['last_fed_at'], where: 'is_partner = 1', orderBy: 'created_at', limit: 1);
    final v = rows.isEmpty ? null : rows.first['last_fed_at'] as String?;
    return v == null ? null : DateTime.parse(v);
  }

  /// 食材 ID → 個数（0 個のものは含めない）
  static Future<Map<String, int>> readInventory(DatabaseExecutor db) async {
    // 追加した順（旧データのリストの順番と同じ。0 個になって消えた食材は、次に入ったときに最後へ）
    final rows = await db.query('inventory', where: 'count > 0', orderBy: 'rowid');
    return {for (final r in rows) r['item_id'] as String: r['count'] as int};
  }

  /// その日に受け取ったおみやげ（食材 ID）
  static Future<Set<String>> readRewardClaims(
      DatabaseExecutor db, String date) async {
    final rows = await db.query('grants',
        columns: ['item_id'],
        where: "kind = 'reward' AND local_date = ?",
        whereArgs: [date],
        orderBy: 'rowid');
    return {for (final r in rows) r['item_id'] as String};
  }

  /// 連続記録（ボーナスの受け取り済みは付与記録から）
  static Future<StreakState> readStreak(DatabaseExecutor db) async {
    final r = (await db.query('streak')).first;
    final run = r['run_id'] as int;
    final ids = {
      for (final g in await db.query('grants',
          columns: ['grant_id'], where: "kind = 'streak'"))
        g['grant_id'] as String
    };
    return StreakState(
      currentStreak: r['current_streak'] as int,
      lastSuccessDate: r['last_success_date'] as String,
      bonusClaimed3: ids.contains(streakGrantId(run, 3)),
      bonusClaimed7: ids.contains(streakGrantId(run, 7)),
      bestStreak: r['best_streak'] as int? ?? 0,
      restTickets: r['rest_tickets'] as int? ?? 0,
    );
  }

  /// その日に受け取ったリワード広告の回数
  static Future<int> readAdRewardCount(DatabaseExecutor db, String date) async {
    final r = await db.rawQuery(
        "SELECT COUNT(*) AS n FROM ad_events WHERE format = 'rewarded' AND event = 'rewarded' AND local_date = ?",
        [date]);
    return r.first['n'] as int;
  }

  /// これまでの合計歩数（表示用）＝ 旧データから引き継いだ累計 ＋ 台帳で数えた歩数
  static Future<int> readCumulativeSteps(DatabaseExecutor db) async {
    final r = await db.rawQuery('''
SELECT (SELECT legacy_lifetime_steps FROM $_h.health_meta WHERE id = 1)
     + (SELECT COALESCE(SUM(counted_steps), 0) FROM $_h.step_days) AS total''');
    return (r.first['total'] as int?) ?? 0;
  }

  /// 育成用エネルギーの記録の合計（Phase 1b は記録のみ。成長には使わない）
  static Future<int> readEnergyTotal(DatabaseExecutor db) async {
    final r = await db.rawQuery(
        'SELECT COALESCE(SUM(amount), 0) AS n FROM $_h.energy_grants');
    return r.first['n'] as int;
  }

  static Future<Map<String, Object?>> readHealthMeta(DatabaseExecutor db) async =>
      (await db.query('$_h.health_meta')).first;

  static Future<Map<String, Object?>> readMeta(DatabaseExecutor db) async =>
      (await db.query('meta')).first;

  static String streakGrantId(int runId, int day) => 'streak:$runId:day$day';
  static String rewardGrantId(String date, String foodId) => 'reward:$date:$foodId';

  /// ペットを DB の行にする
  static Map<String, Object?> petRow(
    Pet pet, {
    required String now,
    DateTime? lastFedAt,
    bool fresh = false,
  }) =>
      {
        'id': pet.id,
        'species_id': 'sanpodori',
        'nickname': pet.name,
        'stage': pet.stage.name,
        'exp': pet.exp,
        'form': pet.form.name,
        'form_until': pet.formUntilDate,
        'last_fed_at': lastFedAt?.toIso8601String(),
        'is_partner': 1,
        'created_at': now,
        'updated_at': now,
        // 新しく始めるペット（リセット）はたまごから。旧データから移すペットは
        // growth_stage を空のままにし、GrowthOps.migratePets が旧 EXP の段階から決める
        if (fresh) ...{
          'growth_stage': 'egg',
          'stage_seen': 'egg',
        },
      };
}
