import 'package:sqflite/sqflite.dart';

import '../../domain/collection/collection.dart';
import '../../domain/island/island.dart';
import '../../domain/pets/gift_taste.dart';
import '../../domain/pets/growth.dart';
import '../../domain/pets/satiety.dart';
import '../db/db_schema.dart';
import 'collection_ops.dart';
import 'growth_ops.dart';
import 'rest_ops.dart';
import 'satiety_ops.dart';
import 'item_ops.dart';
import '../../domain/items/special_items.dart';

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
      notified: {
        for (final r in rows)
          if (r['notified'] == 1) r['area_id'] as String,
      },
    );
  }

  static Future<void> markSeen(Transaction t) => t.rawUpdate(
    'UPDATE island_areas SET seen = 1, notified = 1 WHERE seen = 0',
  );

  /// 発見のお知らせを出した（Phase 6-3d）。受け取り・演出ずみの印は変えない
  static Future<void> markNotified(
    Transaction t, {
    required Iterable<(String, int)> finds,
    required Iterable<String> areas,
  }) async {
    for (final (date, slot) in finds) {
      await t.rawUpdate(
        'UPDATE island_finds SET notified = 1 WHERE local_date = ? AND slot = ?',
        [date, slot],
      );
    }
    for (final id in areas) {
      await t.rawUpdate(
        'UPDATE island_areas SET notified = 1 WHERE area_id = ?',
        [id],
      );
    }
  }

  // ---------------------------------------------------------------------------
  // 探索の結果（Phase 3-2。報告書 78 §3）

  /// 探索を計算する期間（今日を入れて 7 日）
  static const settleDays = 7;

  /// [date] から [n] 日ずらした日（夏時間でも日付だけで計算する）
  static String shiftDate(String date, int n) {
    final d = DateTime.parse(date);
    final s = DateTime.utc(d.year, d.month, d.day + n);
    return '${s.year.toString().padLeft(4, '0')}-'
        '${s.month.toString().padLeft(2, '0')}-${s.day.toString().padLeft(2, '0')}';
  }

  /// 直近 7 日の歩数から、まだ作っていない回の探索の結果を作る（受け取りはまだ）。
  ///
  /// - 歩数は健康データ用 DB の日ごとの記録（実際に取得した日だけ。旧データの日は使わない）。
  ///   取得できていない日は 0 歩として扱わず、何も作らない（あとで取れたら作る）。
  /// - すでにある回は作り直さない（日付・回数が主キー）。遅れて歩数が増えたら、新しく届いた回だけ作る。
  /// - その日に開いていたエリア・その日にいたペットだけで計算する（あとから開いたエリアの素材は出ない）。
  /// - 作った担当・エリア・素材・できごとは変えない。
  ///
  /// 開発用：[stepsByDate] で歩数を直接渡す（健康データには書かない）。[currentAreas] で今のエリア・住人を使う。
  /// 作った回の数を返す。
  static Future<int> settleFinds(
    Transaction t, {
    required String today,
    required String nowIso,
    String? since,
    Map<String, int>? stepsByDate,
    bool currentAreas = false,
    double eventChance = IslandBalance.eventChance,
    double giftChance = IslandBalance.specialFindChance,
    double? baseFind,
  }) async {
    var from = shiftDate(today, -(settleDays - 1));
    if (since != null && since.compareTo(from) > 0) from = since;
    final steps =
        stepsByDate ??
        {
          for (final r in await t.rawQuery(
            'SELECT local_date, max_steps FROM $_h.step_days '
            "WHERE local_date >= ? AND local_date <= ? AND origin = 'fetched' "
            'AND max_steps > 0',
            [from, today],
          ))
            r['local_date'] as String: r['max_steps'] as int,
        };
    if (steps.isEmpty) return 0;
    final pets = await t.query(
      'pets',
      columns: [
        'id', 'nickname', 'species_id', 'growth_stage', 'created_at', //
        'affinity',
      ],
      where: 'growth_stage IS NOT NULL',
      orderBy: 'created_at, id',
    );
    final areaRows = await t.query(
      'island_areas',
      columns: ['area_id', 'unlocked_at'],
    );
    final now = currentAreas ? (await read(t)).unlocked : null;
    // 特殊アイテム（Phase 4d）：これから作る回にだけ効く（作った回は変えない）
    final boosts = [
      for (final b in await ItemOps.activeFindBoosts(t))
        Map<String, Object?>.of(b),
    ];
    // ゆめのちから（Ver.2.1）：これから作る回のうち、何も見つからなかった回だけで抽選する
    final dreams = await DreamDraws.load(t, DateTime.parse(nowIso));
    var made = 0;
    for (final date in steps.keys.toList()..sort()) {
      final have =
          (await t.rawQuery(
                'SELECT COUNT(*) AS n FROM island_finds WHERE local_date = ?',
                [date],
              )).first['n']
              as int;
      if (IslandConfig.current.slotsFor(steps[date]!) <= have) continue;
      final unlocked =
          now ??
          {
            for (final a in IslandCatalog.areas)
              if (a.points == 0) a.id,
            for (final r in areaRows)
              if ((r['unlocked_at'] as String)
                      .substring(0, 10)
                      .compareTo(date) <=
                  0)
                r['area_id'] as String,
          };
      final team = [
        for (final p in pets)
          if (currentAreas ||
              (p['created_at'] as String).substring(0, 10).compareTo(date) <= 0)
            IslandExplorer(
              id: p['id'] as String,
              name: p['nickname'] as String,
              speciesId: p['species_id'] as String,
              stage: GrowthStage.values.byName(p['growth_stage'] as String),
              affinity: p['affinity'] as int,
            ),
      ];
      Map<String, Object?>? usable(SpecialEffect e) {
        for (final b in boosts) {
          if (b['effect'] == e.name &&
              (b['used'] as int) < (b['total'] as int) &&
              date.compareTo(b['start_date'] as String) >= 0) {
            return b;
          }
        }
        return null;
      }

      final clover = usable(SpecialEffect.rareBoost);
      final bag = usable(SpecialEffect.extraMaterial);
      int left(Map<String, Object?>? b) =>
          b == null ? 0 : (b['total'] as int) - (b['used'] as int);
      final finds = IslandExploration.explore(
        date: date,
        steps: steps[date]!,
        unlocked: unlocked,
        explorers: team,
        fromSlot: have,
        eventChance: eventChance,
        rareBoostSlots: left(clover),
        rareBoost: clover == null ? 0 : (clover['rate'] as int) / 100,
        extraSlots: left(bag),
        extraCount: bag == null ? 0 : bag['rate'] as int,
        baseFind: baseFind,
        giftChance: giftChance,
      );
      final dream = await dreams?.day(t, date);
      final taken = dream == null
          ? const <int>{}
          : {
              for (final r in await t.query(
                'island_finds',
                columns: ['slot'],
                where: 'local_date = ?',
                whereArgs: [date],
              ))
                r['slot'] as int,
            };
      for (final f in finds) {
        final treasure = f.found || f.giftItem != null || taken.contains(f.slot)
            ? null
            : dream?.tryFind(f.slot, f.areaId);
        if (treasure != null) {
          await _insertTreasure(t, date, f, dream!, treasure, nowIso);
          made++;
          continue;
        }
        made +=
            await t.rawInsert(
                  'INSERT OR IGNORE INTO island_finds (local_date, slot, area_id, '
                  'pet_id, pet_name, species_id, mate_id, mate_name, event_kind, '
                  'material_id, count, ability, story, created_at, boost, '
                  'gift_item, found, notified, claimed_at) '
                  'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, '
                  '?, ?, ?)',
                  [
                    date,
                    f.slot,
                    f.areaId,
                    f.explorerId,
                    f.explorerName,
                    f.speciesId,
                    f.partnerId,
                    f.partnerName,
                    f.eventKind?.name,
                    f.materialId,
                    // 見つからなかった回は found = 0（count は表の制約のため 1）
                    f.found ? f.count : 1,
                    f.abilityUsed ? 1 : 0,
                    f.story,
                    nowIso,
                    _boostLabel(f, clover, bag),
                    // 特別な発見（Phase 4f）：受け取るときに 1 回だけ足す
                    f.giftItem,
                    f.found ? 1 : 0,
                    // 受け取る物がない回は、お知らせも受け取りもいらない
                    f.found || f.giftItem != null ? 0 : 1,
                    f.found || f.giftItem != null ? null : nowIso,
                  ],
                ) >
                0
            ? 1
            : 0;
      }
      final boostedRare = finds.where((f) => f.rareBoosted).toList();
      if (clover != null && boostedRare.isNotEmpty) {
        await ItemOps.consumeFinds(
          t,
          clover,
          boostedRare.length,
          date,
          boostedRare.where((f) => f.rare).length,
          nowIso,
        );
        clover['used'] = (clover['used'] as int) + boostedRare.length;
      }
      final bagged = finds.where((f) => f.extraByItem > 0).toList();
      if (bag != null && bagged.isNotEmpty) {
        await ItemOps.consumeFinds(
          t,
          bag,
          bagged.length,
          date,
          bagged.fold(0, (n, f) => n + f.extraByItem),
          nowIso,
        );
        bag['used'] = (bag['used'] as int) + bagged.length;
      }
    }
    await dreams?.save(t);
    return made;
  }

  /// たからものを見つけた回（ほかの列の決まりは、ふつうの回と同じ）。
  /// もう持っている物なら、ふつうの素材を 1 つ持ち帰る
  static Future<void> _insertTreasure(
    Transaction t,
    String date,
    ExplorationFind f,
    DreamDay dream,
    ({CollectItem item, IslandMaterial? souvenir, String story}) got,
    String nowIso,
  ) => t.insert('island_finds', {
    'local_date': date,
    'slot': f.slot,
    'area_id': f.areaId,
    'pet_id': dream.petId,
    'pet_name': dream.petName,
    'species_id': dream.speciesId,
    'material_id': got.souvenir?.id ?? '',
    'count': 1,
    'ability': 0,
    'story': got.story,
    'created_at': nowIso,
    'found': got.souvenir == null ? 0 : 1,
    'notified': 0,
    'treasure_id': got.item.id,
  });

  static String? _boostLabel(
    ExplorationFind f,
    Map<String, Object?>? clover,
    Map<String, Object?>? bag,
  ) {
    final ids = [
      if (f.rareBoosted && clover != null) clover['item_id'] as String,
      if (f.extraByItem > 0 && bag != null) bag['item_id'] as String,
    ];
    return ids.isEmpty ? null : ids.join(',');
  }

  /// 島のできごと：直近 7 日の分と、まだ受け取っていない分（新しい日が先）
  static Future<List<IslandFindRecord>> readFinds(
    DatabaseExecutor t,
    String today,
  ) async {
    final rows = await t.query(
      'island_finds',
      where: 'local_date >= ? OR claimed_at IS NULL',
      whereArgs: [shiftDate(today, -(settleDays - 1))],
      orderBy: 'local_date DESC, slot',
    );
    return [
      for (final r in rows)
        if (r['found'] == 0 ||
            IslandCatalog.materialOrNull(r['material_id'] as String) != null)
          IslandFindRecord(
            date: r['local_date'] as String,
            slot: r['slot'] as int,
            areaId: r['area_id'] as String,
            petId: r['pet_id'] as String,
            petName: r['pet_name'] as String,
            speciesId: r['species_id'] as String,
            materialId: r['found'] == 0 ? '' : r['material_id'] as String,
            count: r['found'] == 0 ? 0 : r['count'] as int,
            story: r['story'] as String,
            claimed: r['claimed_at'] != null,
            mateName: r['mate_name'] as String?,
            eventKind: IslandEventKind.values.asNameMap()[r['event_kind']],
            abilityUsed: r['ability'] == 1,
            boost: r['boost'] as String?,
            giftItem: r['gift_item'] as String?,
            treasureId: r['treasure_id'] as String?,
            notified: r['notified'] == 1,
          ),
    ];
  }

  /// 持っている探索素材（0 こは返さない）
  static Future<Map<String, int>> readItems(DatabaseExecutor t) async => {
    for (final r in await t.query(
      'island_items',
      where: 'count > 0',
      orderBy: 'rowid',
    ))
      r['item_id'] as String: r['count'] as int,
  };

  /// まだ受け取っていない結果をまとめて受け取る。素材を足す・図鑑に登録・受け取りの印を
  /// 同じトランザクションで行う（連打・途中終了でも二重にならず、消えもしない）
  static Future<IslandClaim> claim(Transaction t, String nowIso) async {
    final rows = await t.query(
      'island_finds',
      columns: [
        'material_id', 'count', 'gift_item', 'found', //
        'treasure_id', 'local_date', 'pet_id', 'pet_name', 'species_id',
        'area_id',
      ],
      where: 'claimed_at IS NULL',
      orderBy: 'local_date, slot',
    );
    if (rows.isEmpty) return const IslandClaim();
    final treasures = await CollectionOps.claim(t, rows);
    final gifts = <String, int>{};
    for (final r in rows) {
      final g = r['gift_item'] as String?;
      if (g != null) gifts[g] = (gifts[g] ?? 0) + 1;
    }
    for (final e in gifts.entries) {
      await ItemOps.addItem(t, e.key, e.value);
    }
    final found = await GrowthOps.readDiscoveries(t);
    final items = <String, int>{};
    for (final r in rows) {
      if (r['found'] == 0) continue; // 特別な発見・たからものだけの回
      final id = r['material_id'] as String;
      items[id] = (items[id] ?? 0) + (r['count'] as int);
    }
    final fresh = <String>[];
    for (final e in items.entries) {
      await addItem(t, e.key, e.value);
      final key = IslandCatalog.discoveryKey(e.key);
      if (!found.contains(key)) {
        fresh.add(e.key);
        await GrowthOps.discover(t, key, nowIso);
      }
    }
    await t.update('island_finds', {
      'claimed_at': nowIso,
      'notified': 1,
    }, where: 'claimed_at IS NULL');
    return IslandClaim(
      items: items,
      newMaterials: fresh,
      specialItems: gifts,
      treasures: treasures.all,
      newTreasures: treasures.fresh,
    );
  }

  static Future<void> addItem(Transaction t, String id, int n) => t.rawInsert(
    'INSERT INTO island_items (item_id, count) VALUES (?, ?) '
    'ON CONFLICT(item_id) DO UPDATE SET count = count + excluded.count',
    [id, n],
  );

  /// 素材を使う（Phase 3-3）。たべもの：その子と食べる（パートナー・育てている子。Ver.2.1）／
  /// おくりもの：選んだ子におくる。
  /// どちらもなかよし度が増える（下がることはない）。コレクション・たまご・持っていない → null
  static Future<IslandUseResult?> useItem(
    Transaction t,
    String itemId,
    String petId, {
    required DateTime now,
  }) async {
    final m = IslandCatalog.materialOrNull(itemId);
    if (m == null || m.use == MaterialUse.collection) return null;
    final pet = await t.query(
      'pets',
      columns: ['species_id', 'growth_stage', 'is_partner', 'free_since'],
      where: 'id = ?',
      whereArgs: [petId],
    );
    if (pet.isEmpty || pet.first['growth_stage'] == GrowthStage.egg.name) {
      return null;
    }
    // たべものは、パートナーか育てている子だけ（島で自由に暮らす子は、ごはんと同じく対象にしない）
    if (m.use == MaterialUse.food &&
        pet.first['is_partner'] != 1 &&
        pet.first['free_since'] != null) {
      return null;
    }
    final have = await t.query(
      'island_items',
      where: 'item_id = ? AND count > 0',
      whereArgs: [itemId],
    );
    if (have.isEmpty) return null;
    // たべものは、ごはんと同じ決まりで断る（素材は減らない。Phase 4o）。おくりものは断らない
    if (m.use == MaterialUse.food) {
      final r = await RestOps.offer(t, petId, now);
      if (!r.ok) return IslandUseResult(gained: 0, refused: r.line);
    } else {
      await RestOps.cheerUp(t, petId, now);
    }
    final used = await t.rawUpdate(
      'UPDATE island_items SET count = count - 1 WHERE item_id = ? AND count > 0',
      [itemId],
    );
    if (used == 0) return null;
    final species = pet.first['species_id'] as String;
    final gift = m.use == MaterialUse.gift;
    // おくりものは相手の好みで決まる（いまひとつでも増える。Phase 6-3b）
    final gained = gift ? GiftTastes.gain(species, m) : m.value;
    await GrowthOps.addAffinity(t, petId, gained);
    // たべものは満腹度も少し回復する（おくりものは回復しない。Phase 4m）
    await SatietyOps.eat(t, petId, Satiety.islandGain(m.use), now);
    if (!gift) return IslandUseResult(gained: gained);
    // おくって判明した好みを残す（種族ごと。図鑑・プロフィール・おくる相手を選ぶ画面で使う）
    final key = GiftTastes.key(species, itemId);
    final known = await t.query(
      'discoveries',
      where: 'key = ?',
      whereArgs: [key],
    );
    if (known.isEmpty) {
      await GrowthOps.discover(t, key, now.toIso8601String());
    }
    return IslandUseResult(
      gained: gained,
      taste: GiftTastes.of(species, itemId),
      firstTime: known.isEmpty,
    );
  }
}
