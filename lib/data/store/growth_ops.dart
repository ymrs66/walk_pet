import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../domain/pets/bond.dart';
import '../../domain/pets/egg_care.dart';
import '../../domain/pets/food_growth.dart';
import '../../domain/pets/growth.dart';
import '../../domain/pets/pet_care.dart';
import '../../domain/pets/sleep.dart';
import '../../domain/pets/species.dart';
import '../../domain/pets/personality.dart';
import '../db/db_schema.dart';
import 'island_ops.dart';
import 'item_ops.dart';
import 'pet_care_ops.dart';
import 'rest_ops.dart';
import 'satiety_ops.dart';

/// 新しい育成（Phase 2a・2b）の DB 操作。すべてトランザクションの中で呼ぶ。
///
/// ■ エネルギーの扱い（報告書72 §4・報告書73）
/// - 記録（健康データ用 DB `energy_grants`）：歩いた分 `measured`・旧累計 `legacy`・
///   段階を保つための補填 `compensation`・開発用 `bonus` を分けて残す。
/// - 反映（ゲーム用 DB `pets.energy`）：記録の `applied = 0` の分だけ足し、同じトランザクションで
///   `applied = 1` にする → 同期を何度くり返しても二重に足さない。
/// - 健康データ用 DB を失っても（機種変更・削除）、`pets.energy` と段階は残る。
class GrowthOps {
  static const _h = DbSchema.healthAlias;

  // ---------------------------------------------------------------------------
  // 移行（旧 EXP の段階 → 新しい段階）

  /// まだ新しい育成に移していないペット（`growth_stage IS NULL`）を移す。
  /// 1 体ずつ「移したら印が付く」ので、何度呼んでも二重には足さない。
  static Future<int> migratePets(Transaction t, String nowIso) async {
    final rows = await t.query('pets', where: 'growth_stage IS NULL');
    for (final r in rows) {
      final id = r['id'] as String;
      final species = r['species_id'] as String;
      final config = GrowthConfig.of(species);
      final mapped = GrowthRules.fromLegacyStage(r['stage'] as String);
      // 1. まだ反映していない記録（旧累計・これまでに歩いた分）を足す
      var energy = (r['energy'] as int) + await _takeUnapplied(t, id, nowIso);
      // 2. 旧データで到達していた段階を下げない：足りない分を補填として記録して足す
      final floor = config.threshold(mapped.stage);
      if (energy < floor) {
        await t.insert('$_h.energy_grants', {
          'pet_id': id,
          'local_date': null,
          'source': 'compensation',
          'amount': floor - energy,
          'created_at': nowIso,
          'applied': 1,
        });
        energy = floor;
      }
      final stage = GrowthRules.advance(
        current: mapped.stage,
        energy: energy,
        branch: mapped.branch,
        config: config,
      );
      await t.update(
        'pets',
        {
          'growth_stage': stage.name,
          'branch': mapped.branch,
          'energy': energy,
          // なかよし度は旧 EXP を引き継ぐ（ごはんで増えていた値）
          'affinity': max(r['affinity'] as int, r['exp'] as int),
          // 旧データで見ていた段階までは演出済み。エネルギーでさらに進んだ分は演出する
          'stage_seen': mapped.stage.name,
          'stage': GrowthRules.toLegacyStage(stage),
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await discover(t, DiscoveryKey.species(species), nowIso);
      await _discoverPath(t, species, stage, mapped.branch, nowIso);
      final form = r['form'] as String;
      if (form != 'normal') await discover(t, DiscoveryKey.form(form), nowIso);
    }
    if (rows.isNotEmpty) {
      await t.rawUpdate(
        'UPDATE meta SET rules_version = MAX(rules_version, 2)',
      );
    }
    return rows.length;
  }

  // ---------------------------------------------------------------------------
  // 反映

  /// 反映していない記録を、記録に書かれたペットに足し、段階を進める（下がらない）。
  /// 記録のペットがいなければ（リセット前の記録など）パートナーに足す。
  /// 戻り値：段階が進んだペットの ID
  static Future<List<String>> applyEnergy(Transaction t, String nowIso) async {
    final pending = await t.rawQuery(
      'SELECT pet_id, SUM(amount) AS n FROM $_h.energy_grants '
      'WHERE applied = 0 GROUP BY pet_id',
    );
    if (pending.isEmpty) return const [];
    final partner = await partnerId(t);
    final add = <String, int>{};
    for (final p in pending) {
      final exists = await t.query(
        'pets',
        columns: ['id'],
        where: 'id = ? AND growth_stage IS NOT NULL',
        whereArgs: [p['pet_id']],
      );
      final target = exists.isNotEmpty ? p['pet_id'] as String : partner;
      if (target == null) continue;
      add.update(
        target,
        (n) => n + (p['n'] as int),
        ifAbsent: () => p['n'] as int,
      );
    }
    // 歩いた分は島の探索ポイントにも（同じ印で二重にしない）
    await IslandOps.accrueUnapplied(t, nowIso);
    // 特殊アイテムのブースト（Phase 4d）：同じ印で二重にしない。追加分は別の記録に残す
    final boosted = await ItemOps.applyStepBoosts(t, nowIso);
    for (final e in boosted.entries) {
      if (e.value <= 0) continue;
      final exists = await t.query(
        'pets',
        columns: ['id'],
        where: 'id = ? AND growth_stage IS NOT NULL',
        whereArgs: [e.key],
      );
      if (exists.isEmpty) continue;
      add.update(e.key, (n) => n + e.value, ifAbsent: () => e.value);
    }
    await t.rawUpdate(
      'UPDATE $_h.energy_grants SET applied = 1 WHERE applied = 0',
    );
    final advanced = <String>[];
    for (final e in add.entries) {
      if (await addEnergy(t, e.key, e.value, nowIso)) {
        advanced.add(e.key);
      }
    }
    return advanced;
  }

  /// ペットのエネルギーを足し、段階を進める。進んだら true
  static Future<bool> addEnergy(
    Transaction t,
    String petId,
    int amount,
    String nowIso,
  ) async {
    final rows = await t.query('pets', where: 'id = ?', whereArgs: [petId]);
    if (rows.isEmpty) return false;
    final r = rows.first;
    final energy = (r['energy'] as int) + max(0, amount).toInt();
    final current = GrowthStage.values.byName(r['growth_stage'] as String);
    final branch = r['branch'] as String?;
    final stage = GrowthRules.advance(
      current: current,
      energy: energy,
      branch: branch,
      config: GrowthConfig.of(r['species_id'] as String),
    );
    await t.update(
      'pets',
      {
        'energy': energy,
        'growth_stage': stage.name,
        'stage': GrowthRules.toLegacyStage(stage),
        'updated_at': nowIso,
        // かえったときから、おなかがすきはじめる（Phase 4m）
        if (current == GrowthStage.egg && stage != current) ...{
          'satiety_at': DateTime.parse(nowIso).toUtc().toIso8601String(),
          // たまごを続けてなでた回数を持ちこさない（生まれてすぐ「困り顔」にしない。Ver.2.1）
          'pat_streak': 0,
          'pat_at': null,
        },
      },
      where: 'id = ?',
      whereArgs: [petId],
    );
    if (stage != current) {
      await _discoverPath(t, r['species_id'] as String, stage, branch, nowIso);
    }
    return stage != current;
  }

  /// いまのしきい値に足りているのに、段階が前のままのペットを進める（下がらない）。
  /// しきい値を小さくしたアップデートの後、次に歩くのを待たずに育つように。
  /// エネルギーは変えない。何度呼んでも同じ。進んだ数を返す
  static Future<int> settleStages(Transaction t, String nowIso) async {
    var n = 0;
    for (final r in await t.query('pets', where: 'growth_stage IS NOT NULL')) {
      if (needsSettle(r) && await addEnergy(t, r['id'] as String, 0, nowIso)) {
        n++;
      }
    }
    return n;
  }

  /// [settleStages] で段階が進む行か
  static bool needsSettle(Map<String, Object?> r) {
    final current = GrowthStage.values.byName(r['growth_stage'] as String);
    return GrowthRules.advance(
          current: current,
          energy: r['energy'] as int,
          branch: r['branch'] as String?,
          config: GrowthConfig.of(r['species_id'] as String),
        ) !=
        current;
  }

  static Future<int> _takeUnapplied(
    Transaction t,
    String petId,
    String nowIso,
  ) async {
    await IslandOps.accrueUnapplied(t, nowIso, petId: petId);
    final r = await t.rawQuery(
      'SELECT COALESCE(SUM(amount), 0) AS n FROM $_h.energy_grants '
      'WHERE applied = 0 AND pet_id = ?',
      [petId],
    );
    await t.rawUpdate(
      'UPDATE $_h.energy_grants SET applied = 1 WHERE applied = 0 AND pet_id = ?',
      [petId],
    );
    return r.first['n'] as int;
  }

  // ---------------------------------------------------------------------------
  // 分岐・演出・なかよし度

  /// おとなの分岐を選ぶ。選べる状態（こどもで、エネルギーが足りていて、未選択）のときだけ。
  /// 一度選んだら変えない。
  static Future<bool> chooseBranch(
    Transaction t,
    String petId,
    String branch,
    String nowIso,
  ) async {
    final rows = await t.query('pets', where: 'id = ?', whereArgs: [petId]);
    if (rows.isEmpty) return false;
    final r = rows.first;
    if (r['branch'] != null) return false;
    final stage = GrowthStage.values.byName(r['growth_stage'] as String);
    final energy = r['energy'] as int;
    if (!GrowthRules.branchPending(
      stage,
      energy,
      null,
      config: GrowthConfig.of(r['species_id'] as String),
    )) {
      return false;
    }
    final next = GrowthRules.advance(
      current: stage,
      energy: energy,
      branch: branch,
      config: GrowthConfig.of(r['species_id'] as String),
    );
    await t.update(
      'pets',
      {
        'branch': branch,
        'growth_stage': next.name,
        'stage': GrowthRules.toLegacyStage(next),
        'updated_at': nowIso,
      },
      where: 'id = ?',
      whereArgs: [petId],
    );
    await _discoverPath(t, r['species_id'] as String, next, branch, nowIso);
    return true;
  }

  static Future<void> markEvolutionSeen(
    Transaction t,
    String petId,
    DateTime now,
  ) async {
    await t.rawUpdate(
      'UPDATE pets SET stage_seen = growth_stage WHERE id = ?',
      [petId],
    );
    // 進化してすぐ眠らないように
    await RestOps.cheerUp(t, petId, now);
  }

  /// なかよし度を足す（0 未満にはしない）
  static Future<void> addAffinity(Transaction t, String petId, int n) =>
      t.rawUpdate(
        'UPDATE pets SET affinity = MAX(0, affinity + ?) WHERE id = ?',
        [n, petId],
      );

  /// なかよし度が初めて最大になったペットに印を付ける（Phase 6-3c）。印は消さないので、
  /// 下がってからもう一度最大になっても、演出は 1 回だけ。達成記録のごほうびは `achievements` が守る
  static Future<void> markBondMax(Transaction t) => t.rawUpdate(
    'UPDATE pets SET bond_max = 1 WHERE bond_max IS NULL '
    'AND growth_stage IS NOT NULL AND growth_stage != ? AND affinity >= ?',
    [GrowthStage.egg.name, BondLevel.maxAffinity],
  );

  static Future<void> markBondMaxSeen(Transaction t, List<String> ids) async {
    for (final id in ids) {
      await t.update(
        'pets',
        {'bond_max': 2},
        where: 'id = ? AND bond_max = 1',
        whereArgs: [id],
      );
    }
  }

  /// ふれあい（タップ）。1 日 [GrowthConfig.touchDailyLimit] 回まで、なかよし度 +1。
  /// 増えたら true（中身は [pat]。ホームと島で同じ回数・同じ機嫌を使う）
  static Future<bool> touch(
    Transaction t,
    String petId,
    String today, {
    DateTime? now,
  }) async => (await pat(t, petId, today: today, now: now))?.gained ?? false;

  /// なでる（Phase 4e）。性格・なかよし度・続けてなでた回数で反応を決めて保存する。
  ///
  /// - なかよし度 +1 は 1 日 [GrowthConfig.touchDailyLimit] 回まで（困っている・怒っているときは増えない）
  /// - 怒ったとき、一部の性格だけ −1（1 匹 1 日 1 回まで・0 未満にはしない）。
  ///   下がった日は `sulk_date` に残すので、再起動・パートナー交代では元に戻らない
  /// - 育成エネルギー・成長段階は変えない（たまごだけは、なかよし度と同じ回数まで少し育つ。
  ///   Ver.2.1。[EggCare]。日付を戻しても、回数は数えなおさない）
  /// - [personality] は開発用の上書き（ふだんは種族のマスターデータ）
  /// - 画面で寝ていた（[shownAsleep]）ときは、起きるか・まだ寝ているかだけ（Phase 4o）。
  ///   なかよし度・きょうなでた回数は変えない。連打しても、起きたあとはふつうの反応になる
  /// - 起こされて不機嫌なあいだは、なですぎのときと同じに嫌がる（下がる上限も同じ 1 日 −1）
  /// - [clock]・[rest] は開発用（時間帯・状態の固定）
  static Future<PatOutcome?> pat(
    Transaction t,
    String petId, {
    required String today,
    DateTime? now,
    Personality? personality,
    bool shownAsleep = false,
    DateTime? clock,
    PetRest? rest,
  }) async {
    final rows = await t.query('pets', where: 'id = ?', whereArgs: [petId]);
    if (rows.isEmpty) return null;
    final r = rows.first;
    final at = now ?? DateTime.now();
    final egg = r['growth_stage'] == GrowthStage.egg.name;
    bool isToday(String column) => egg
        ? EggCare.doneToday(r[column] as String?, today)
        : r[column] == today;
    final count = isToday('touch_date') ? r['touch_count'] as int : 0;
    final prev = (r['pat_streak'] as int?) ?? 0;
    final lastAt = DateTime.tryParse((r['pat_at'] as String?) ?? '');
    final streak = PatRules.nextStreak(prev, lastAt, at);
    final p = personality ?? Personalities.of(r['species_id'] as String);
    final state = egg
        ? PetRest.awake
        : rest ??
              SleepRules.of(
                fromRow(r, today: today),
                at,
                clock: clock,
                personality: p,
              );
    if (shownAsleep && state == PetRest.sleeping) {
      final o = SleepRules.touchSleeping(
        petId: petId,
        speciesId: r['species_id'] as String,
        personality: p,
        affinity: r['affinity'] as int,
        taps: streak,
        now: at,
      );
      if (o.reaction == PatReaction.asleep) {
        await t.update(
          'pets',
          {'pat_streak': streak, 'pat_at': at.toIso8601String()},
          where: 'id = ?',
          whereArgs: [petId],
        );
      } else {
        await RestOps.wake(t, petId, at);
      }
      return o;
    }
    final grumpy = state == PetRest.grumpy;
    final outcome = PatRules.react(
      personality: p,
      affinity: r['affinity'] as int,
      // 不機嫌なあいだは、平気な回数をもう使い切ったのと同じに数える
      streak: grumpy
          ? streak + PatRules.tolerance(p, Closeness.of(r['affinity'] as int))
          : streak,
      prevStreak: prev,
      wasReset: streak == 1 && prev > 0,
      touchesToday: count,
      sulkedToday: isToday('sulk_date'),
      dailyLimit: GrowthConfig.touchDailyLimit,
      seed: streak + count + petId.hashCode.abs(),
      egg: egg,
    );
    await t.update(
      'pets',
      {
        'pat_streak': streak,
        'pat_at': at.toIso8601String(),
        'awake_at': at.toUtc().toIso8601String(),
        if (outcome.gained) ...{
          'touch_date': count > 0 ? r['touch_date'] : today,
          'touch_count': count + 1,
        },
        if (outcome.sulked) 'sulk_date': today,
      },
      where: 'id = ?',
      whereArgs: [petId],
    );
    if (outcome.gained) await addAffinity(t, petId, 1);
    if (outcome.sulked) await addAffinity(t, petId, -1);
    if (egg && outcome.gained) {
      final g = await _careGrowth(t, r, EggCare.patGrowth, today, at);
      return outcome.grown(g.amount, evolved: g.evolved);
    }
    return outcome;
  }

  /// たまごをあたためる（Ver.2.1。[EggCare]）。1 匹 1 日 1 回。2 回目からは何も変えない
  static Future<WarmOutcome> warm(
    Transaction t,
    String petId, {
    required String today,
    required DateTime now,
  }) async {
    final rows = await t.query('pets', where: 'id = ?', whereArgs: [petId]);
    if (rows.isEmpty || rows.first['growth_stage'] != GrowthStage.egg.name) {
      return WarmOutcome.unavailable;
    }
    final r = rows.first;
    if (EggCare.doneToday(r['warm_date'] as String?, today)) {
      return WarmOutcome.already;
    }
    await t.update(
      'pets',
      {'warm_date': today},
      where: 'id = ?',
      whereArgs: [petId],
    );
    await addAffinity(t, petId, EggCare.warmAffinity);
    final g = await _careGrowth(t, r, EggCare.warmGrowth, today, now);
    return WarmOutcome(WarmStatus.warmed, growth: g.amount, evolved: g.evolved);
  }

  /// お世話の分を育成エネルギーに足し、ごはんと同じ「きょう入った量」にも数える。
  /// [r]：お世話の前の行
  static Future<({int amount, bool evolved})> _careGrowth(
    Transaction t,
    Map<String, Object?> r,
    int gain,
    String today,
    DateTime now,
  ) async {
    final id = r['id'] as String;
    final date = r['food_growth_date'] as String?;
    final used = FoodGrowth.usedToday(
      date,
      (r['food_growth_today'] as int?) ?? 0,
      today,
    );
    final amount = EggCare.amount(gain, used);
    if (amount <= 0) return (amount: 0, evolved: false);
    await t.update(
      'pets',
      {
        'food_growth_date': FoodGrowth.saveDate(date, today),
        'food_growth_today': used + amount,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    final evolved = await addEnergy(t, id, amount, now.toIso8601String());
    return (amount: amount, evolved: evolved);
  }

  /// 開発用：機嫌をもどす（続けてなでた回数を 0 に）
  static Future<void> calmDown(Transaction t, String petId) => t.update(
    'pets',
    {'pat_streak': 0, 'pat_at': null, 'woke_at': null},
    where: 'id = ?',
    whereArgs: [petId],
  );

  // ---------------------------------------------------------------------------
  // 図鑑

  static Future<void> discover(Transaction t, String key, String nowIso) =>
      t.insert('discoveries', {
        'key': key,
        'first_at': nowIso,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);

  /// たまごから今の段階までを「見た」ことにする（分岐は選んだものだけ）
  static Future<void> _discoverPath(
    Transaction t,
    String species,
    GrowthStage stage,
    String? branch,
    String nowIso,
  ) async {
    await discover(t, DiscoveryKey.species(species), nowIso);
    for (final s in GrowthStage.values) {
      if (s.index > stage.index) break;
      final b = s.index >= GrowthStage.adult.index ? branch : null;
      await discover(t, DiscoveryKey.stage(species, s, b), nowIso);
    }
  }

  // ---------------------------------------------------------------------------
  // 複数のペット（Phase 2b）

  static Future<String?> partnerId(DatabaseExecutor t) async {
    final r = await t.query(
      'pets',
      columns: ['id'],
      where: 'is_partner = 1',
      orderBy: 'created_at',
      limit: 1,
    );
    return r.isEmpty ? null : r.first['id'] as String;
  }

  /// 新しいたまごを迎えて、パートナーにする。今のパートナーがおとな以上のときだけ。
  /// 前のパートナーは一緒に暮らす（消さない）。
  static Future<String?> adoptEgg(
    Transaction t, {
    required String speciesId,
    required String name,
    required String newId,
    required String nowIso,
    bool includeCandidates = false,
  }) async {
    // 公開していない種族・まだエリアが開いていない種族は迎えない（画面だけに頼らない。Phase 4i）
    final areas = {
      for (final r in await t.query('island_areas', columns: ['area_id']))
        r['area_id'] as String,
    };
    if (!SpeciesCatalog.canAdopt(
      speciesId,
      areas,
      includeCandidates: includeCandidates,
    )) {
      return null;
    }
    // 育成途中の子がいたら迎えない（パートナーかどうかに関係なく）
    final all = await t.query('pets', columns: ['growth_stage']);
    if (all.any((p) => p['growth_stage'] == null)) return null;
    if (!GrowthRules.canAdoptEgg(
      all.map((p) => GrowthStage.values.byName(p['growth_stage'] as String)),
    )) {
      return null;
    }
    // 育成枠（Phase 4n。前から枠より多い人はそのまま、新しいお迎えだけ待つ）
    if (!PetCare.hasRoom(await PetCareOps.raising(t))) return null;
    await SatietyOps.keepAll(t, DateTime.parse(nowIso));
    await t.update('pets', {'is_partner': 0});
    await t.insert('pets', {
      'id': newId,
      'species_id': speciesId,
      'nickname': name,
      'stage': 'stage1',
      'exp': 0,
      'form': 'normal',
      'is_partner': 1,
      'created_at': nowIso,
      'updated_at': nowIso,
      'growth_stage': GrowthStage.egg.name,
      'stage_seen': GrowthStage.egg.name,
      'energy': 0,
      'affinity': 0,
    });
    await discover(t, DiscoveryKey.species(speciesId), nowIso);
    await discover(
      t,
      DiscoveryKey.stage(speciesId, GrowthStage.egg, null),
      nowIso,
    );
    return newId;
  }

  /// パートナーを替える（歩数は替えた後の同期から新しいパートナーに入る）
  static Future<bool> setPartner(
    Transaction t,
    String petId, {
    required DateTime now,
  }) async {
    final exists = await t.query('pets', where: 'id = ?', whereArgs: [petId]);
    // 島で自由に暮らす子は、お迎えしてから（Phase 4n）
    if (exists.isEmpty || exists.first['free_since'] != null) return false;
    await SatietyOps.keepAll(t, now);
    await t.update('pets', {'is_partner': 0});
    await t.update(
      'pets',
      {'is_partner': 1},
      where: 'id = ?',
      whereArgs: [petId],
    );
    return true;
  }

  // ---------------------------------------------------------------------------
  // 読み込み

  static PetGrowth fromRow(Map<String, Object?> r, {required String today}) {
    final stage = GrowthStage.values.byName(
      (r['growth_stage'] as String?) ??
          GrowthRules.fromLegacyStage(r['stage'] as String).stage.name,
    );
    return PetGrowth(
      id: r['id'] as String,
      speciesId: r['species_id'] as String,
      name: r['nickname'] as String,
      stage: stage,
      branch: r['branch'] as String?,
      energy: r['energy'] as int,
      affinity: r['affinity'] as int,
      stageSeen: GrowthStage.values.byName(
        (r['stage_seen'] as String?) ?? stage.name,
      ),
      isPartner: r['is_partner'] == 1,
      form: r['form'] as String,
      createdAt: r['created_at'] as String,
      touchesToday:
          r['touch_date'] == today ||
              // たまごは、日付を戻しても数えなおさない（[pat] と同じ）
              r['growth_stage'] == GrowthStage.egg.name &&
                  EggCare.doneToday(r['touch_date'] as String?, today)
          ? r['touch_count'] as int
          : 0,
      patStreak: (r['pat_streak'] as int?) ?? 0,
      patAt: r['pat_at'] as String?,
      sulkedToday: r['sulk_date'] == today,
      lastFedAt: DateTime.tryParse((r['last_fed_at'] as String?) ?? ''),
      satiety: (r['satiety'] as num?)?.toDouble(),
      satietyAt: DateTime.tryParse((r['satiety_at'] as String?) ?? ''),
      freeSince: DateTime.tryParse((r['free_since'] as String?) ?? ''),
      wokeAt: DateTime.tryParse((r['woke_at'] as String?) ?? ''),
      awakeAt: DateTime.tryParse((r['awake_at'] as String?) ?? ''),
      fullTries: (r['full_tries'] as int?) ?? 0,
      fullAt: DateTime.tryParse((r['full_at'] as String?) ?? ''),
      bondMax: (r['bond_max'] as int?) ?? 0,
      foodGrowthToday: FoodGrowth.usedToday(
        r['food_growth_date'] as String?,
        (r['food_growth_today'] as int?) ?? 0,
        today,
      ),
      warmedToday: EggCare.doneToday(r['warm_date'] as String?, today),
      formUntil: DateTime.tryParse((r['form_until'] as String?) ?? ''),
      dreamLeft: (r['dream_left'] as int?) ?? 0,
    );
  }

  static Future<List<PetGrowth>> readPets(
    DatabaseExecutor t, {
    required String today,
  }) async {
    final rows = await t.query('pets', orderBy: 'is_partner DESC, created_at');
    return [for (final r in rows) fromRow(r, today: today)];
  }

  /// 図鑑に、いまいるペットの種族と今までの段階が入っていなければ足す。
  /// 新しく作ったペット（リセット直後・開発用データ）は移行を通らないため。
  /// 何度呼んでも同じ（すでにある記録はそのまま）。足したら true。
  static Future<bool> discoverExistingPets(Transaction t, String nowIso) async {
    final found = await readDiscoveries(t);
    final rows = await t.query(
      'pets',
      columns: ['species_id', 'growth_stage', 'branch'],
      where: 'growth_stage IS NOT NULL',
    );
    var added = false;
    for (final r in rows) {
      final species = r['species_id'] as String;
      final stage = GrowthStage.values.byName(r['growth_stage'] as String);
      final branch = r['branch'] as String?;
      if (found.contains(DiscoveryKey.species(species)) &&
          found.contains(
            DiscoveryKey.stage(
              species,
              stage,
              stage.index >= GrowthStage.adult.index ? branch : null,
            ),
          )) {
        continue;
      }
      await _discoverPath(t, species, stage, branch, nowIso);
      added = true;
    }
    return added;
  }

  static Future<Set<String>> readDiscoveries(DatabaseExecutor t) async {
    final rows = await t.query('discoveries', columns: ['key']);
    return {for (final r in rows) r['key'] as String};
  }

  /// きろく用：日ごとの歩数（取得できなかった日は steps = null）
  static Future<List<Map<String, Object?>>> readStepDays(
    DatabaseExecutor t, {
    required String from,
    required String to,
  }) => t.query(
    '$_h.step_days',
    columns: ['local_date', 'steps', 'max_steps', 'status'],
    where: 'local_date >= ? AND local_date <= ?',
    whereArgs: [from, to],
    orderBy: 'local_date',
  );
}
