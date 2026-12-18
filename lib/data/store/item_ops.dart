import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../domain/items/special_items.dart';
import '../../domain/pets/satiety.dart';
import '../db/db_schema.dart';
import 'growth_ops.dart';
import 'island_ops.dart';
import 'rest_ops.dart';
import 'satiety_ops.dart';

/// 特殊アイテム・ブースト（Phase 4d）の DB 操作。すべてトランザクションの中で呼ぶ。
///
/// ■ 二重にしないしくみ
/// - 歩数のブーストは、育成エネルギーの記録（`energy_grants`）を `applied = 1` にするのと
///   **同じトランザクション**で計算する（[applyStepBoosts]）。同期・再起動・遅れて届いた歩数でも、
///   1 つの記録に効くのは 1 回だけ。
/// - 探索のブーストは、探索の結果を**新しく作るとき**だけ効く（作った回は作り直さない）。
/// - アイテムを減らす・効果を始める・使った量を進めるは、どれも同じトランザクション。
class ItemOps {
  static const _h = DbSchema.healthAlias;

  static Future<void> addItem(Transaction t, String id, int n) => t.rawInsert(
    'INSERT INTO special_items (item_id, count) VALUES (?, ?) '
    'ON CONFLICT(item_id) DO UPDATE SET count = count + excluded.count',
    [id, n],
  );

  static Future<Map<String, int>> readItems(DatabaseExecutor t) async => {
    for (final r in await t.query(
      'special_items',
      where: 'count > 0',
      orderBy: 'rowid',
    ))
      r['item_id'] as String: r['count'] as int,
  };

  /// 手に入れたことのあるどうぐを図鑑に残す（Phase 6-3b）。`special_items` の行は使い切っても
  /// 残る（0 こ）ので、前から持っていた物・使い切った物も入る。何度呼んでも同じ
  static Future<void> discoverOwned(
    Transaction t,
    String nowIso,
  ) => t.rawInsert(
    'INSERT OR IGNORE INTO discoveries (key, first_at) '
    "SELECT '${SpecialItems.discoveryPrefix}' || item_id, ? FROM special_items",
    [nowIso],
  );

  /// 使用中の効果と、終わったことをまだ知らせていない効果
  static Future<List<ActiveBoost>> readBoosts(DatabaseExecutor t) async {
    final rows = await t.query(
      'item_boosts',
      where: 'ended_at IS NULL OR end_seen = 0',
      orderBy: 'id',
    );
    return [
      for (final r in rows)
        if (SpecialEffect.values.asNameMap()[r['effect']] case final e?)
          ActiveBoost(
            id: r['id'] as int,
            itemId: r['item_id'] as String,
            effect: e,
            total: r['total'] as int,
            used: r['used'] as int,
            rate: r['rate'] as int,
            startDate: r['start_date'] as String,
            petId: r['pet_id'] as String?,
            ended: r['ended_at'] != null,
          ),
    ];
  }

  /// 終わった効果を知らせた
  static Future<void> markEndSeen(Transaction t) => t.rawUpdate(
    'UPDATE item_boosts SET end_seen = 1 WHERE ended_at IS NOT NULL AND end_seen = 0',
  );

  /// アイテムを使う。
  ///
  /// [stepsConfirmed]：使う直前の同期で、今日の歩数を確認できた。できなかったときは、
  /// 使う前の歩数があとから届いても効かないように、あしたの歩数から効かせる（安全側）。
  static Future<ItemUseResult> use(
    Transaction t,
    String itemId, {
    required String today,
    required bool stepsConfirmed,
    required DateTime now,
  }) async {
    final item = SpecialItems.byId(itemId);
    if (item == null) return const ItemUseResult(ItemUseStatus.none);
    final have = await t.query(
      'special_items',
      columns: ['count'],
      where: 'item_id = ? AND count > 0',
      whereArgs: [itemId],
    );
    if (have.isEmpty) return const ItemUseResult(ItemUseStatus.none);
    final nowIso = now.toIso8601String();
    final partner = await GrowthOps.partnerId(t);
    var result = const ItemUseResult(ItemUseStatus.used);

    switch (item.effect) {
      case SpecialEffect.affinity:
        if (partner == null) {
          return const ItemUseResult(ItemUseStatus.notApplicable);
        }
        await GrowthOps.addAffinity(t, partner, item.rate);
        await SatietyOps.eat(t, partner, Satiety.specialGain(item), now);
        await RestOps.cheerUp(t, partner, now);
        result = ItemUseResult(ItemUseStatus.used, gained: item.rate);
      case SpecialEffect.dreamExtend:
        final until = partner == null
            ? null
            : await dreamUntil(t, partner, now);
        if (until == null) {
          return const ItemUseResult(ItemUseStatus.notApplicable);
        }
        await t.update(
          'pets',
          {
            'form_until': until
                .add(Duration(days: item.rate))
                .toIso8601String(),
            'updated_at': nowIso,
          },
          where: 'id = ?',
          whereArgs: [partner],
        );
        result = ItemUseResult(ItemUseStatus.used, gained: item.rate);
      case SpecialEffect.energyBoost:
      case SpecialEffect.islandBoost:
      case SpecialEffect.rareBoost:
      case SpecialEffect.extraMaterial:
        final active = await t.query(
          'item_boosts',
          columns: ['id'],
          // 島で自由に暮らす子に使った効果は止まっているので、数えない（Phase 4n）
          where:
              'effect = ? AND ended_at IS NULL AND (pet_id IS NULL OR pet_id '
              'NOT IN (SELECT id FROM pets WHERE free_since IS NOT NULL))',
          whereArgs: [item.effect.name],
        );
        if (active.isNotEmpty) {
          return const ItemUseResult(ItemUseStatus.alreadyActive);
        }
        if (item.effect == SpecialEffect.energyBoost && partner == null) {
          return const ItemUseResult(ItemUseStatus.notApplicable);
        }
        // 使う前に届いている歩数は、効果なしで先に反映する（使う前の歩数には効かない）
        await GrowthOps.applyEnergy(t, nowIso);
        await t.insert('item_boosts', {
          'item_id': item.id,
          'effect': item.effect.name,
          'pet_id': item.effect == SpecialEffect.energyBoost ? partner : null,
          'start_date': stepsConfirmed ? today : IslandOps.shiftDate(today, 1),
          'total': max(1, item.amount),
          'rate': item.rate,
          'started_at': nowIso,
        });
        result = ItemUseResult(
          ItemUseStatus.used,
          startsTomorrow: !stepsConfirmed,
        );
    }
    await t.rawUpdate(
      'UPDATE special_items SET count = count - 1 WHERE item_id = ? AND count > 0',
      [itemId],
    );
    return result;
  }

  /// ゆめのすがたの終わる時刻（ゆめのすがたでなければ null）
  static Future<DateTime?> dreamUntil(
    DatabaseExecutor t,
    String petId,
    DateTime now,
  ) async {
    final rows = await t.query(
      'pets',
      columns: ['form', 'form_until'],
      where: 'id = ?',
      whereArgs: [petId],
    );
    if (rows.isEmpty || rows.first['form'] == 'normal') return null;
    final until = DateTime.tryParse(rows.first['form_until'] as String? ?? '');
    if (until == null || !until.isAfter(now)) return null;
    return until;
  }

  /// 歩数のブースト。まだ反映していない「実際に歩いた分」の記録に効かせる。
  /// [GrowthOps.applyEnergy] の中で、記録に `applied = 1` を付ける**前に**呼ぶ。
  ///
  /// - 効果を始めた日（`start_date`）より前の日の記録には効かない（遅れて届いた過去の歩数）。
  /// - 育成エネルギーは、使ったペットに付いた記録だけ（パートナーを替えたら、戻すまで止まる）。
  /// - 残りを超えた歩数には効かない。使い切ったら終わり（終わったことはあとで知らせる）。
  ///
  /// 戻り値：ペットごとの追加エネルギー。島の探索ポイントはここで足す。
  static Future<Map<String, int>> applyStepBoosts(
    Transaction t,
    String nowIso,
  ) async {
    final boosts = await t.query(
      'item_boosts',
      where: 'ended_at IS NULL AND effect IN (?, ?)',
      whereArgs: [
        SpecialEffect.energyBoost.name,
        SpecialEffect.islandBoost.name,
      ],
      orderBy: 'id',
    );
    if (boosts.isEmpty) return const {};
    final grants = await t.rawQuery(
      'SELECT pet_id, local_date, amount FROM $_h.energy_grants '
      "WHERE applied = 0 AND source = 'measured' AND local_date IS NOT NULL "
      'AND amount > 0 ORDER BY id',
    );
    final energy = <String, int>{};
    var islandExtra = 0;
    for (final b in boosts) {
      final isEnergy = b['effect'] == SpecialEffect.energyBoost.name;
      final total = b['total'] as int;
      final rate = b['rate'] as int;
      final start = b['start_date'] as String;
      final petId = b['pet_id'] as String?;
      var used = b['used'] as int;
      final before = used;
      for (final g in grants) {
        if (used >= total) break;
        final date = g['local_date'] as String;
        if (date.compareTo(start) < 0) continue;
        if (isEnergy && g['pet_id'] != petId) continue;
        final steps = min(g['amount'] as int, total - used);
        final extra = SpecialItems.extraFor(used, steps, rate);
        used += steps;
        await t.insert('boost_grants', {
          'boost_id': b['id'],
          'target': isEnergy ? 'energy' : 'island_points',
          'pet_id': isEnergy ? petId : null,
          'local_date': date,
          'base': steps,
          'extra': extra,
          'created_at': nowIso,
        });
        if (isEnergy) {
          energy.update(petId!, (n) => n + extra, ifAbsent: () => extra);
        } else {
          islandExtra += extra;
        }
      }
      if (used != before) {
        await t.update(
          'item_boosts',
          {'used': used, if (used >= total) 'ended_at': nowIso},
          where: 'id = ?',
          whereArgs: [b['id']],
        );
      }
    }
    await IslandOps.addPoints(t, islandExtra, nowIso);
    return energy;
  }

  /// 探索のブースト（使用中のもの）。[IslandOps.settleFinds] が使う
  static Future<List<Map<String, Object?>>> activeFindBoosts(
    DatabaseExecutor t,
  ) => t.query(
    'item_boosts',
    where: 'ended_at IS NULL AND effect IN (?, ?)',
    whereArgs: [SpecialEffect.rareBoost.name, SpecialEffect.extraMaterial.name],
    orderBy: 'id',
  );

  /// 探索のブーストを [n] 回ぶん進める（使い切ったら終わり）
  static Future<void> consumeFinds(
    Transaction t,
    Map<String, Object?> boost,
    int n,
    String date,
    int extra,
    String nowIso,
  ) async {
    if (n <= 0) return;
    final used = (boost['used'] as int) + n;
    final total = boost['total'] as int;
    await t.update(
      'item_boosts',
      {'used': min(used, total), if (used >= total) 'ended_at': nowIso},
      where: 'id = ?',
      whereArgs: [boost['id']],
    );
    await t.insert('boost_grants', {
      'boost_id': boost['id'],
      'target': 'island_find',
      'local_date': date,
      'base': n,
      'extra': extra,
      'created_at': nowIso,
    });
  }
}
