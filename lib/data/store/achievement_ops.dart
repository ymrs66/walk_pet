import 'package:sqflite/sqflite.dart';

import '../../domain/achievements/achievements.dart';
import '../../domain/pets/growth.dart';
import 'growth_ops.dart';
import 'island_ops.dart';
import 'item_ops.dart';

/// 達成記録（Phase 4f）。書き込みのトランザクションの中で呼ぶ。
class AchievementOps {
  /// いまのデータ（判定用）
  static Future<AchievementFacts> facts(DatabaseExecutor t) async {
    final pets = await t.query(
      'pets',
      columns: ['species_id', 'growth_stage', 'affinity', 'is_partner'],
      where: 'growth_stage IS NOT NULL',
    );
    final streak = await t.query('streak', columns: ['best_streak']);
    return AchievementFacts(
      discoveries: await GrowthOps.readDiscoveries(t),
      pets: [
        for (final r in pets)
          PetFact(
            speciesId: r['species_id'] as String,
            stage: GrowthStage.values.byName(r['growth_stage'] as String),
            affinity: r['affinity'] as int,
            isPartner: r['is_partner'] == 1,
          ),
      ],
      unlockedAreas: (await IslandOps.read(t)).unlocked,
      bestStreak: streak.isEmpty
          ? 0
          : (streak.first['best_streak'] as int?) ?? 0,
    );
  }

  /// 満たしている達成を記録し、ごほうびを足す。新しく達成した ID を返す。
  ///
  /// 達成の行は `INSERT OR IGNORE`（ID が主キー）。**行を書けたときだけ**アイテムを足すので、
  /// 何度呼んでも・同じ達成が別の処理と重なっても、ごほうびは 1 回だけ。
  /// 前からのユーザーも、最初に呼ばれたときに、すでに満たしている分を 1 回だけ認定する。
  static Future<List<String>> evaluate(Transaction t, String nowIso) async {
    final done = {
      for (final r in await t.query('achievements', columns: ['id']))
        r['id'] as String,
    };
    if (done.length >= Achievements.all.length) return const [];
    final met = Achievements.metIds(await facts(t));
    final fresh = <String>[];
    for (final id in met) {
      if (done.contains(id)) continue;
      final reward = Achievements.byId(id)?.reward;
      final n = await t.rawInsert(
        'INSERT OR IGNORE INTO achievements (id, achieved_at, reward_item) '
        'VALUES (?, ?, ?)',
        [id, nowIso, reward],
      );
      if (n <= 0) continue;
      final changed =
          (await t.rawQuery('SELECT changes() AS c')).first['c'] as int;
      if (changed == 0) continue;
      if (reward != null) await ItemOps.addItem(t, reward, 1);
      fresh.add(id);
    }
    return fresh;
  }

  static Future<List<AchievementRecord>> read(DatabaseExecutor t) async => [
    for (final r in await t.query('achievements', orderBy: 'achieved_at, id'))
      AchievementRecord(
        id: r['id'] as String,
        achievedAt: r['achieved_at'] as String,
        reward: r['reward_item'] as String?,
        seen: r['seen'] == 1,
      ),
  ];

  static Future<void> markSeen(Transaction t) =>
      t.update('achievements', {'seen': 1}, where: 'seen = 0');
}
