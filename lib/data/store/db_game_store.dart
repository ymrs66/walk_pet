import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../core/clock.dart';
import '../../core/config/build_flags.dart';
import '../../domain/pets/food_taste.dart';
import '../../domain/island/island.dart';
import '../../domain/pets/egg_care.dart';
import '../../domain/pets/growth.dart';
import '../../domain/pets/pet_care.dart';
import '../../domain/pets/appetite.dart';
import '../../domain/pets/food_growth.dart';
import '../../domain/pets/personality.dart';
import '../../domain/pets/sleep.dart';
import '../../domain/pets/species.dart';
import '../../domain/services/feed_rules.dart';
import '../../domain/services/pet_name.dart';
import '../../domain/services/streak_service.dart';
import '../../domain/services/ad_policy.dart';
import '../../domain/services/walk_streak.dart';
import '../db/db_schema.dart';
import '../db/game_database.dart';
import '../db/legacy_archive.dart';
import '../db/game_db_reader.dart';
import '../models/daily_reward_state.dart';
import '../models/food.dart';
import '../models/inventory_item.dart';
import '../models/pet.dart';
import '../models/step_state.dart';
import '../models/streak_state.dart';
import '../repositories/health_repository.dart';
import 'game_store.dart';
import 'achievement_ops.dart';
import 'collection_ops.dart';
import 'growth_ops.dart';
import 'island_ops.dart';
import 'item_ops.dart';
import '../../domain/items/special_items.dart';
import '../../domain/pets/satiety.dart';
import 'pet_care_ops.dart';
import 'rest_ops.dart';
import 'satiety_ops.dart';
import 'daily_rule.dart';
import 'step_ledger.dart';

/// SQLite で動く [GameStore]（Phase 1b 1b-4・1b-5）。
///
/// ■ 整合性のきまり
/// 1. 書き込みは 1 つの操作 = 1 つのトランザクション（[GameDatabase.write]）。途中で落ちても
///    「全部反映」か「何も反映されない」のどちらか（報酬の記録と食材、ごはんの EXP と食材など）。
/// 2. トランザクションの中では、メモリ上の値ではなく **DB の最新の値を読んで**計算する。
/// 3. 書き込みの最後に、同じトランザクションの中で画面用の状態（[GameSnapshot]）を読み直す。
/// 4. 画面への反映は [SnapshotRevisionGate] を通し、**今より新しい版だけ**受け入れる
///    （終わる順番が前後しても、古い状態で新しい状態を上書きしない）。
class DbGameStore extends GameStore {
  DbGameStore._(this.db, this._random, this.devData);

  /// [db] は移行済みであること
  /// [devData]：開発用データ（公開前の種族を数える・特殊アイテムの広告報酬。[DevSandbox]）だけ true
  static Future<DbGameStore> open(
    GameDatabase db, {
    Random? random,
    bool devData = false,
  }) async {
    final store = DbGameStore._(
      db,
      random ?? Random(),
      devData && BuildFlags.devTools,
    );
    // 当日に確認した歩数だけを反映する決まりへの切り替え（Phase 6-5）。**どの同期よりも先**に、
    // 始める日と、それまでの連続記録・おやすみ券を確定する（1 回だけ）
    if (!(await db.read(DailyRule.started)).value) {
      await db.write('startDailyRule', (w) async {
        await DailyRule.start(w.txn, AppClock.now());
        w.checkpoint('done');
      });
    }
    // 新しい育成への移行（まだのペットだけ。何度開いても二重に足さない）
    final pending = await db.read(
      (t) => t.query('pets', columns: ['id'], where: 'growth_stage IS NULL'),
    );
    if (pending.value.isNotEmpty) {
      await db.write(
        'migrateGrowth',
        (w) => GrowthOps.migratePets(w.txn, AppClock.now().toIso8601String()),
      );
    }
    // 育てやすくなったアップデート（報告書 150）：もう足りている子を、開いたときに進める
    final ready = await db.read(
      (t) => t.query('pets', where: 'growth_stage IS NOT NULL'),
    );
    if (ready.value.any(GrowthOps.needsSettle)) {
      await db.write(
        'settleStages',
        (w) => GrowthOps.settleStages(w.txn, AppClock.now().toIso8601String()),
      );
    }
    await store._discoverExistingPets();
    // 満腹度（Phase 4m）：アップデートした・作ったばかりのペットに、はじめの値を 1 回だけ入れる
    final hungerless = await db.read(
      (t) => t.query('pets', columns: ['id'], where: 'satiety IS NULL'),
    );
    if (hungerless.value.isNotEmpty) {
      await db.write(
        'startSatiety',
        (w) => SatietyOps.start(w.txn, AppClock.now()),
      );
    }
    // 思い出の品（Ver.2.1）：前からの達成分のきねんひんと、いま変身中の子のゆめのちからを、
    // 1 回だけ登録する（目標の認定・ごほうびは、今までどおり最初の書き込みのとき）
    if (!(await db.read(CollectionOps.started)).value) {
      await db.write('startCollection', (w) async {
        await CollectionOps.start(w.txn, AppClock.now());
        w.checkpoint('done');
      });
    }
    final r = await db.read(store._readSnapshot);
    store._gate.accept(r.revision);
    store._snapshot = r.value.withRevision(r.revision);
    return store;
  }

  final GameDatabase db;
  final Random _random;

  /// 開発用データ（[DevSandbox]）か。公開前の機能をデータ層でも止めるために使う：
  /// 達成記録で公開前の種族も数える・動画で特殊アイテムを渡す（Phase 4k）のは、ここが true のときだけ
  final bool devData;
  final _gate = SnapshotRevisionGate();
  late GameSnapshot _snapshot;

  @override
  GameSnapshot get snapshot => _snapshot;

  @override
  bool get usesDatabase => true;

  // ---------------------------------------------------------------------------

  Future<T> _write<T>(
    String operation,
    Future<T> Function(DbWriter w) body,
  ) async {
    final r = await db.write(operation, (w) async {
      final value = await body(w);
      // 新しく迎えたペットの満腹度を数えはじめる（Phase 4m）
      await SatietyOps.start(w.txn, AppClock.now());
      // なかよし度が初めて最大になった印・手に入れたどうぐの図鑑（Phase 6-3）
      await GrowthOps.markBondMax(w.txn);
      // 達成記録（Phase 4f）：どの書き込みのあとでも同じトランザクションで判定する。
      // 達成の行を初めて書けたときだけごほうびを足すので、二重にならない
      final achieved = await AchievementOps.evaluate(
        w.txn,
        _nowIso,
        speciesPool: {
          for (final s in SpeciesCatalog.available(includeCandidates: devData))
            s.id,
        },
      );
      // きねんひん（Ver.2.1）：目標の認定と同じトランザクションで登録する
      await CollectionOps.award(w.txn, achieved, AppClock.now());
      await ItemOps.discoverOwned(w.txn, _nowIso);
      return (value, await _readSnapshot(w.txn));
    });
    _publish(r.value.$2, r.revision);
    return r.value.$1;
  }

  void _publish(GameSnapshot s, int revision, {bool allowSame = false}) {
    if (!_gate.accept(revision, allowSame: allowSame)) return;
    _snapshot = s.withRevision(revision);
    onChanged?.call(_snapshot);
  }

  Future<GameSnapshot> _readSnapshot(DatabaseExecutor t) async {
    final today = GameDatabase.dateString(AppClock.now());
    final inv = await GameDbReader.readInventory(t);
    final hmeta = await GameDbReader.readHealthMeta(t);
    final restarted = const {
      'restored_without_health',
      'erased',
    }.contains(hmeta['reset_reason']);
    return GameSnapshot(
      pet: await GameDbReader.readPet(t) ?? Pet.defaultPet,
      lastFedAt: await GameDbReader.readLastFedAt(t),
      inventory: [
        for (final e in inv.entries)
          InventoryItem(foodId: e.key, count: e.value),
      ],
      rewardState: DailyRewardState(
        date: today,
        claimedRewardIds: (await GameDbReader.readRewardClaims(
          t,
          today,
        )).toList(),
      ),
      streak: await GameDbReader.readStreak(t),
      totalSteps: await GameDbReader.readCumulativeSteps(t),
      adRewardsToday: await GameDbReader.readAdRewardCount(t, today),
      revision: -1,
      stepsCountedSince: restarted
          ? hmeta['ledger_start_date'] as String?
          : null,
      pets: await GrowthOps.readPets(t, today: today),
      discoveries: await GrowthOps.readDiscoveries(t),
      island: await IslandOps.read(t),
      islandFinds: await IslandOps.readFinds(t, today),
      islandItems: await IslandOps.readItems(t),
      specialItems: await ItemOps.readItems(t),
      boosts: await ItemOps.readBoosts(t),
      achievements: await AchievementOps.read(t),
      collection: await CollectionOps.read(t),
    );
  }

  @override
  Future<void> reload() async {
    final r = await db.read(_readSnapshot);
    _publish(r.value, r.revision, allowSame: true);
  }

  // ---------------------------------------------------------------------------
  // ペット

  static Future<void> _savePet(
    Transaction t,
    Pet pet,
    String nowIso, {
    DateTime? lastFedAt,
  }) async {
    if (!pet.isTransformed) await CollectionOps.keepLastForm(t, pet.id);
    await t.update(
      'pets',
      {
        'nickname': pet.name,
        'exp': pet.exp,
        // 段階（stage・growth_stage）は GrowthOps だけが変える（旧 EXP の段階で上書きしない）
        'form': pet.form.name,
        'form_until': pet.formUntilDate,
        'updated_at': nowIso,
        if (lastFedAt != null) 'last_fed_at': lastFedAt.toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [pet.id],
    );
  }

  static Future<Pet> _pet(Transaction t) async =>
      await GameDbReader.readPet(t) ?? Pet.defaultPet;

  /// ごはん・名前などの相手（Ver.2.1）。[petId] が null ならパートナー。
  /// 指定した子がいなければ null（ほかの子で代わりにしない）
  static Future<Pet?> _target(Transaction t, String? petId) async =>
      petId == null
      ? await _pet(t)
      : await GameDbReader.readPet(t, petId: petId);

  /// ごはんをあげられる子か：パートナー、または育てている子（島で自由に暮らす子は対象にしない。
  /// 報告書 165 §3-2）
  static Future<bool> _canFeed(Transaction t, String petId) async {
    final rows = await t.query(
      'pets',
      columns: ['is_partner', 'free_since'],
      where: 'id = ?',
      whereArgs: [petId],
    );
    if (rows.isEmpty) return false;
    return rows.first['is_partner'] == 1 || rows.first['free_since'] == null;
  }

  /// [petId]（null ならパートナー）が、まだたまごか
  static Future<bool> _isEgg(Transaction t, String? petId) async {
    final id = petId ?? await GrowthOps.partnerId(t);
    if (id == null) return false;
    final rows = await t.query(
      'pets',
      columns: ['growth_stage'],
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isNotEmpty &&
        rows.first['growth_stage'] == GrowthStage.egg.name;
  }

  static Future<void> _addItem(Transaction t, String foodId, int n) async {
    final updated = await t.rawUpdate(
      'UPDATE inventory SET count = count + ? WHERE item_id = ?',
      [n, foodId],
    );
    if (updated == 0) {
      await t.insert('inventory', {'item_id': foodId, 'count': n});
    }
  }

  /// 変身の期限（Ver.2.1）：パートナーだけでなく、育てている子・島で暮らす子の全員を見る。
  /// 期限の切れた子だけを元のすがたに戻す。姿と期限のほかは変えない（育ち・なかよし度・もちものはそのまま）。
  /// 書く直前にもう一度確かめるので、同時に呼ばれても二重に戻さない（戻した子は、もう対象にならない）
  @override
  Future<bool> expireFormIfNeeded() async {
    // 期限の切れた子がいなければ書き込まない（同期のたびに版を進めない）
    final waiting = await db.read(_expiredForms);
    if (waiting.value.isEmpty) return false;
    return _write('expireForm', (w) async {
      final expired = await _expiredForms(w.txn);
      if (expired.isEmpty) return false;
      final now = AppClock.now().toIso8601String();
      for (final pet in expired) {
        await _savePet(w.txn, pet.clearForm(), now);
      }
      return true;
    });
  }

  /// 変身の期限が切れている子（全員）
  static Future<List<Pet>> _expiredForms(DatabaseExecutor t) async {
    final rows = await t.query(
      'pets',
      columns: ['id'],
      where: "form != 'normal'",
      orderBy: 'created_at, id',
    );
    return [
      for (final r in rows)
        if (await GameDbReader.readPet(t, petId: r['id'] as String)
            case final p? when p.isTransformed && p.isFormExpired)
          p,
    ];
  }

  @override
  Future<bool> feed(String foodId) async => (await offerFood(foodId)).ok;

  @override
  Future<FeedResult> offerFood(
    String foodId, {
    Personality? personality,
    String? petId,
  }) async {
    final food = findFoodById(foodId);
    if (food == null) return FeedResult.unavailable;
    return _write('feed', (w) async {
      final t = w.txn;
      final now = AppClock.now();
      // 相手を先に確かめる（いない・あげられない子なら、何も減らさない。ほかの子で代わりにしない）
      if (petId != null && !await _canFeed(t, petId)) {
        return FeedResult.unavailable;
      }
      // たまごは食べない（Ver.2.1。？の木の実も）。食材は減らさない。お世話は [warmEgg]・[pat]
      if (await _isEgg(t, petId)) return FeedResult.unavailable;
      final have = await t.query(
        'inventory',
        where: 'item_id = ? AND count > 0',
        whereArgs: [foodId],
      );
      if (have.isEmpty) return FeedResult.unavailable;
      final before = await _target(t, petId);
      if (before == null) return FeedResult.unavailable;
      final updated = FeedRules.apply(before, food, now, _random);
      if (updated == null) return FeedResult.unavailable;
      // ごはんで育つ量（Ver.2.1）：食べる前の満腹度・段階・きょうの量で決める
      final today = GameDatabase.dateString(now);
      final growRow = (await t.query(
        'pets',
        columns: [
          'species_id',
          'growth_stage',
          'free_since',
          'is_partner',
          'satiety',
          'satiety_at',
          'food_growth_date',
          'food_growth_today',
        ],
        where: 'id = ?',
        whereArgs: [updated.id],
      )).firstOrNull;
      // おなかいっぱいなら断る（Phase 4o）。食材・なかよし度・満腹度・最後に食べた時刻は変えない。
      // 変身の木の実は、おなかのためではないので断らない
      if (food.kind == FoodKind.normal) {
        final r = await RestOps.offer(
          t,
          updated.id,
          now,
          personality: personality,
        );
        if (!r.ok) return r;
      } else {
        await RestOps.cheerUp(t, updated.id, now);
      }
      await _savePet(t, updated, now.toIso8601String(), lastFedAt: now);
      // 木の実で変身した（変身しなおした）：ゆめのちからを満タンに（Ver.2.1）
      if (food.kind != FoodKind.normal && updated.isTransformed) {
        await CollectionOps.charge(
          t,
          updated.id,
          wasActive: before.isTransformed && !before.isFormExpired,
          now: now,
        );
      }
      // なかよし度（歩数の成長とは別。育成エネルギーは下で、1 日の上限の中だけ少し増える）。
      // 種族ごとの好みで小さく増減する（最低 +1。Phase 4）
      final species = await t.query(
        'pets',
        columns: ['species_id'],
        where: 'id = ?',
        whereArgs: [updated.id],
      );
      final base = food.kind == FoodKind.normal ? food.expValue : 1;
      await GrowthOps.addAffinity(
        t,
        updated.id,
        food.kind == FoodKind.normal && species.isNotEmpty
            ? FoodTastes.affinityGain(
                base,
                FoodTastes.of(species.first['species_id'] as String, foodId),
              )
            : base,
      );
      if (species.isNotEmpty) {
        // 満腹度（Phase 4m）：ごはんと同じトランザクション（食材だけ減る・満腹度だけ増える、をなくす）
        await SatietyOps.eat(
          t,
          updated.id,
          Satiety.foodGain(species.first['species_id'] as String, foodId),
          now,
        );
      }
      if (updated.isTransformed && updated.form != before.form) {
        await GrowthOps.discover(
          t,
          DiscoveryKey.form(updated.form.name),
          now.toIso8601String(),
        );
      }
      // ごはんで少し育つ（Ver.2.1）。食材を減らすのと同じトランザクションで、
      // 育成エネルギーと、その日の量を一緒に書く（片方だけ・二重に入る、をなくす）。
      // 歩数の台帳（health）には書かない
      var growth = 0;
      var evolved = false;
      if (growRow != null && growRow['growth_stage'] != null) {
        final stage = GrowthStage.values.byName(
          growRow['growth_stage'] as String,
        );
        final date = growRow['food_growth_date'] as String?;
        final used = FoodGrowth.usedToday(
          date,
          (growRow['food_growth_today'] as int?) ?? 0,
          today,
        );
        // 食べる前の満腹度（相棒以外は下限 50。たまごは数えない）
        var full = Satiety.exact(
          (growRow['satiety'] as num?)?.toDouble(),
          DateTime.tryParse((growRow['satiety_at'] as String?) ?? ''),
          now,
        );
        if (growRow['is_partner'] != 1 && full < Satiety.residentFloor) {
          full = Satiety.residentFloor.toDouble();
        }
        final p = FoodGrowth.preview(
          speciesId: growRow['species_id'] as String,
          foodId: foodId,
          stage: stage,
          isFree: growRow['free_since'] != null,
          satiety: full.round(),
          usedToday: used,
        );
        if (p.amount > 0) {
          growth = p.amount;
          final iso = now.toIso8601String();
          evolved = await GrowthOps.addEnergy(t, updated.id, growth, iso);
          await t.update(
            'pets',
            {
              'food_growth_date': FoodGrowth.saveDate(date, today),
              'food_growth_today': used + growth,
            },
            where: 'id = ?',
            whereArgs: [updated.id],
          );
        }
      }
      w.checkpoint('pet');
      final left = (have.first['count'] as int) - 1;
      if (left > 0) {
        await t.update(
          'inventory',
          {'count': left},
          where: 'item_id = ?',
          whereArgs: [foodId],
        );
      } else {
        await t.delete('inventory', where: 'item_id = ?', whereArgs: [foodId]);
      }
      return growth > 0
          ? FeedResult(FeedStatus.fed, growth: growth, evolved: evolved)
          : FeedResult.fed;
    });
  }

  @override
  Future<String?> rename(String input, {String? petId}) async {
    final name = PetName.normalize(input);
    final done = await _write('rename', (w) async {
      final pet = await _target(w.txn, petId);
      if (pet == null) return false;
      await _savePet(
        w.txn,
        pet.renamed(name),
        AppClock.now().toIso8601String(),
      );
      return true;
    });
    return done ? name : null;
  }

  // ---------------------------------------------------------------------------
  // おみやげ・連続ボーナス・広告の報酬

  @override
  Future<bool> claimReward(String foodId, int steps, String stepsDate) async {
    final food = findFoodById(foodId);
    if (food == null) return false;
    final now = AppClock.now();
    final today = GameDatabase.dateString(now);
    // 前の日の歩数で今日のおみやげを受け取らない
    if (stepsDate != today || steps < food.requiredSteps) return false;
    return _write('claimReward', (w) async {
      final inserted = await w.insertOrIgnore('grants', {
        'grant_id': GameDbReader.rewardGrantId(today, foodId),
        'kind': 'reward',
        'item_id': foodId,
        'amount': 1,
        'local_date': today,
        'created_at': now.toIso8601String(),
      });
      if (!inserted) return false; // 受け取り済み
      w.checkpoint('grant');
      await _addItem(w.txn, foodId, 1);
      return true;
    });
  }

  /// SQLite では連続記録も台帳から数え直す（[settleWalks] と同じ）。
  /// 古い方法（今日の歩数だけで判定し、連続の番号でボーナスを数える）と混ぜないため。
  @override
  Future<List<StreakBonus>> updateStreak(int todaySteps, String date) =>
      settleWalks(todaySteps: todaySteps, date: date);

  /// おみやげの自動付与と連続記録（Phase 1c）。1 つのトランザクション：
  /// 途中で落ちても「付与の記録と食材」「連続記録とボーナス」はそろって残るか、何も残らない。
  @override
  Future<List<StreakBonus>> settleWalks({
    required int? todaySteps,
    required String date,
  }) {
    return _write('settleWalks', (w) async {
      final t = w.txn;
      final now = AppClock.now();
      final today = GameDatabase.dateString(now);
      final nowIso = now.toIso8601String();
      final meta = await GameDbReader.readMeta(t);
      final maxSeen = meta['max_seen_date'] as String?;
      // 端末の時刻が戻っている（前に見た日より前）→ 付与も連続記録も変えない（報告書26 §5.7）
      if (maxSeen != null && today.compareTo(maxSeen) < 0) return const [];
      await t.rawUpdate(
        'UPDATE meta SET max_seen_date = ?, '
        'souvenir_seen_rowid = COALESCE(souvenir_seen_rowid, '
        '(SELECT COALESCE(MAX(rowid), 0) FROM grants))',
        [today],
      );
      final start =
          (await GameDbReader.readHealthMeta(t))['ledger_start_date']
              as String? ??
          today;
      // 0. 島の探索（直近 7 日、新しく届いた回だけ。受け取りは島のできごとの画面で）
      await IslandOps.settleFinds(
        t,
        today: today,
        nowIso: nowIso,
        since: start,
      );

      // きょうの歩数を確認できたときだけ、ここまでの時間を「数えた」とする（Ver.2.1。ゆめのちから用）。
      // 確認できなかった時間の変身は、つぎに確認できたときに数える
      if (todaySteps != null) {
        await t.update('meta', {
          'dream_settled_at': now.toUtc().toIso8601String(),
        });
      }

      // 1. 歩数のおみやげ：台帳の日ごと（台帳を始めた日〜今日）、まだ付与していない分だけ。
      //    取得できていない日（steps が NULL で、前に取れた値もない）は max_steps = 0 → 付与しない
      final eligible = allFoods
          .map((f) => '(max_steps >= ${f.requiredSteps})')
          .join(' + ');
      final rows = await t.rawQuery(
        'SELECT local_date, max_steps FROM $_h.step_days d '
        'WHERE local_date >= ? AND local_date <= ? AND max_steps >= ? '
        "AND (SELECT COUNT(*) FROM grants g WHERE g.kind = 'reward' "
        'AND g.local_date = d.local_date) < ($eligible) '
        'ORDER BY local_date',
        [start, today, allFoods.map((f) => f.requiredSteps).reduce(min)],
      );
      for (final r in rows) {
        final day = r['local_date'] as String;
        final steps = r['max_steps'] as int;
        for (final food in allFoods) {
          if (steps < food.requiredSteps) continue;
          final inserted = await w.insertOrIgnore('grants', {
            'grant_id': GameDbReader.rewardGrantId(day, food.id),
            'kind': 'reward',
            'item_id': food.id,
            'amount': 1,
            'local_date': day,
            'created_at': nowIso,
          });
          if (inserted) await _addItem(t, food.id, 1);
        }
      }
      w.checkpoint('rewards');

      // 1b. 育成エネルギー：まだ反映していない記録だけペットに足す（段階は下がらない）
      await GrowthOps.applyEnergy(t, nowIso);
      w.checkpoint('energy');

      // 2. 連続記録（まだ判定していない日だけ）
      final row = (await t.query('streak')).first;
      var anchorDate = row['anchor_date'] as String?;
      WalkStreakAnchor anchor;
      if (anchorDate == null) {
        // アップデート・移行の後の最初の同期：今の連続記録を引き継ぐ
        anchor = WalkStreakAnchor.fromLegacy(
          currentStreak: row['current_streak'] as int,
          lastSuccessDate: row['last_success_date'] as String,
          today: today,
        );
        await t.update('streak', {
          'anchor_date': anchor.date,
          'anchor_streak': anchor.streak,
          'anchor_run_start': anchor.runStart,
          'best_streak': max(
            row['best_streak'] as int,
            row['current_streak'] as int,
          ),
        });
      } else {
        anchor = WalkStreakAnchor(
          date: anchorDate,
          streak: row['anchor_streak'] as int,
          runStart: row['anchor_run_start'] as String?,
          tickets: row['anchor_tickets'] as int,
        );
      }
      final dayRows = await t.query(
        '$_h.step_days',
        columns: ['local_date', 'max_steps', 'steps', 'status'],
        where: 'local_date > ? AND local_date <= ?',
        whereArgs: [anchor.date, today],
      );
      final result = WalkStreak.compute(
        anchor: anchor,
        days: {
          for (final d in dayRows)
            d['local_date'] as String: WalkDay(
              maxSteps: d['max_steps'] as int,
              // false：開いたが取得に失敗した日（0 歩とは区別する）
              hasValue: d['steps'] != null && d['status'] != 'no_data',
            ),
        },
        ledgerStart: start,
        today: today,
        knownSuccess: (row['current_streak'] as int) > 0
            ? row['last_success_date'] as String
            : '',
      );
      final best = (await t.query('streak')).first['best_streak'] as int;
      await t.update('streak', {
        'current_streak': result.streak,
        'last_success_date': result.lastSuccessDate,
        'rest_tickets': result.tickets,
        'best_streak': max(best, result.best),
        // 昨日までの判定はここで確定する（あとから変えない）
        if (result.settled case final a?) ...{
          'anchor_date': a.date,
          'anchor_streak': a.streak,
          'anchor_run_start': a.runStart,
          'anchor_tickets': a.tickets,
        },
      });
      for (final d in result.restDays) {
        await w.insertOrIgnore('rest_days', {'local_date': d});
      }
      w.checkpoint('streak');

      // 3. 連続ボーナス：同じ連続の中では 3 日・7 日それぞれ 1 回だけ。
      //    遅れて届いた歩数で 2 つの連続がつながっても、その期間にもう受け取っていれば渡さない
      final granted = <StreakBonus>[];
      for (final b in result.bonuses) {
        final day = b.bonus == StreakBonus.day3 ? 3 : 7;
        final already = await t.rawQuery(
          "SELECT 1 FROM grants WHERE kind = 'streak' AND grant_id LIKE ? "
          'AND local_date >= ? LIMIT 1',
          ['%:day$day', b.runStart],
        );
        if (already.isNotEmpty) continue;
        await t.insert('grants', {
          'grant_id': 'streak:${b.runStart}:day$day',
          'kind': 'streak',
          'item_id': WalkStreak.bonusFood,
          'amount': 1,
          'local_date': b.reachedDate,
          'created_at': nowIso,
        });
        await _addItem(t, WalkStreak.bonusFood, 1); // きのみ 1 個（従来どおり）
        granted.add(b.bonus);
      }
      return granted;
    });
  }

  static const _h = DbSchema.healthAlias;

  @override
  Future<Souvenirs> pendingSouvenirs() async {
    final r = await db.read((t) async {
      final seen =
          (await GameDbReader.readMeta(t))['souvenir_seen_rowid'] as int?;
      if (seen == null) return const Souvenirs();
      final rows = await t.rawQuery(
        'SELECT rowid AS id, kind, item_id, amount, local_date FROM grants '
        "WHERE rowid > ? AND kind IN ('reward', 'streak') ORDER BY rowid",
        [seen],
      );
      final items = <String, int>{};
      final days = <String>{};
      var bonuses = 0;
      var upTo = seen;
      for (final g in rows) {
        final id = g['item_id'] as String?;
        if (id != null) {
          items.update(
            id,
            (n) => n + (g['amount'] as int),
            ifAbsent: () => g['amount'] as int,
          );
        }
        if (g['kind'] == 'streak') {
          bonuses++;
        } else if (g['local_date'] != null) {
          days.add(g['local_date'] as String);
        }
        upTo = max(upTo, g['id'] as int);
      }
      return Souvenirs(
        items: items,
        days: days.length,
        streakBonuses: bonuses,
        upTo: upTo,
      );
    });
    return r.value;
  }

  @override
  Future<void> markSouvenirsSeen(int upTo) async {
    await db.write('souvenirsSeen', (w) async {
      await w.txn.rawUpdate(
        'UPDATE meta SET souvenir_seen_rowid = MAX(COALESCE(souvenir_seen_rowid, 0), ?)',
        [upTo],
      );
    });
  }

  @override
  Future<AdGrantResult> grantAdReward({
    required String sessionId,
    required String foodId,
    String placement = 'inventory',
  }) async {
    // 特殊アイテム（Phase 4k）：方針が決まるまでは開発用データだけ。画面・広告の側でも止めているが、
    // ふだんのデータに入らないことをここでも守る
    final special = SpecialItems.byId(foodId) != null;
    if (special && !devData) {
      throw StateError('特殊アイテムの広告報酬は開発用データだけ');
    }
    final now = AppClock.now();
    final today = GameDatabase.dateString(now);
    return _write('adReward', (w) async {
      final t = w.txn;
      final seen = await t.query(
        'ad_events',
        where: "session_id = ? AND event = 'rewarded'",
        whereArgs: [sessionId],
      );
      if (seen.isNotEmpty) return AdGrantResult.duplicate;
      // 回数はその視聴を始めた日に数える（日付をまたいで届いた報酬で翌日の回数を減らさない）
      final shown = await t.query(
        'ad_events',
        columns: ['local_date'],
        where: "session_id = ? AND event = 'shown'",
        whereArgs: [sessionId],
      );
      final countDate = shown.isEmpty
          ? today
          : shown.first['local_date'] as String;
      await t.insert('ad_events', {
        'session_id': sessionId,
        'format': 'rewarded',
        'placement': placement,
        'event': 'rewarded',
        'local_date': countDate,
        'created_at': now.toIso8601String(),
      });
      await t.insert('grants', {
        'grant_id': 'ad:$sessionId',
        'kind': 'ad',
        'item_id': foodId,
        'amount': 1,
        'local_date': today,
        'created_at': now.toIso8601String(),
      });
      w.checkpoint('event');
      // 特殊アイテムは食材（inventory）とは別の表
      await (special ? ItemOps.addItem(t, foodId, 1) : _addItem(t, foodId, 1));
      return AdGrantResult.granted;
    });
  }

  @override
  Future<void> recordAdEvent({
    String? sessionId,
    required String format,
    required String placement,
    required String event,
  }) async {
    final now = AppClock.now();
    await db.write('adEvent', (w) async {
      await w.txn.insert('ad_events', {
        'session_id': sessionId,
        'format': format,
        'placement': placement,
        'event': event,
        'local_date': GameDatabase.dateString(now),
        'created_at': now.toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    });
  }

  @override
  Future<AdHistoryStats> adHistoryStats() async {
    final today = GameDatabase.dateString(AppClock.now());
    final r = await db.read((t) async {
      final count = await t.rawQuery(
        "SELECT COUNT(*) AS n FROM ad_events WHERE format = 'interstitial' AND event = 'shown' AND local_date = ?",
        [today],
      );
      // 最後に記録した出来事（時刻の大きさではなく記録した順。時刻を戻した後の置き直しを効かせる）
      final last = await t.rawQuery(
        "SELECT created_at FROM ad_events WHERE format IN ('interstitial', 'rewarded') AND event IN ('shown', 'dismissed', 'clock_reset') ORDER BY id DESC LIMIT 1",
      );
      final lastAd = await t.rawQuery(
        "SELECT created_at FROM ad_events WHERE format = 'interstitial' AND event IN ('shown', 'dismissed', 'clock_reset') ORDER BY id DESC LIMIT 1",
      );
      DateTime? at(List<Map<String, Object?>> r) =>
          r.isEmpty ? null : DateTime.parse(r.first['created_at'] as String);
      return AdHistoryStats(
        interstitialsToday: count.first['n'] as int,
        lastFullScreenAt: at(last),
        lastInterstitialAt: at(lastAd),
      );
    });
    return r.value;
  }

  // ---------------------------------------------------------------------------
  // 歩数台帳

  @override
  Future<bool> recordSteps(
    StepState steps,
    HealthRepository health, {
    bool Function()? stillValid,
  }) async {
    final now = AppClock.now();
    final window = (await db.read(
      (t) => StepLedger.windowFor(t, steps.date),
    )).value;
    var value = steps.loadFailed ? null : steps.steps;
    // タイムゾーンが変わって区間が前の日と重なる → 重ならない区間で取り直す
    if (value != null &&
        window.start != StepLedger.naturalWindow(steps.date).start) {
      final end = window.end.isAfter(now) ? now : window.end;
      value = await health.getStepsInRange(window.start, end);
    }
    return _write('recordSteps', (w) async {
      // 書き込む直前にもう一度確かめる：取得のあいだに日付が変わった・アプリが裏へ回ったときは、
      // 古い結果を捨てて「取得できなかった」とする（別の日の歩数として保存しない）
      final at = AppClock.now();
      final today = GameDatabase.dateString(at);
      final seen =
          (await GameDbReader.readMeta(w.txn))['max_seen_date'] as String?;
      // 端末の時刻が戻っている間は、台帳も変えない
      if (seen != null && today.compareTo(seen) < 0) return true;
      if (steps.date != today || !(stillValid?.call() ?? true)) value = null;
      await StepLedger.record(w, steps.date, value, now: at, window: window);
      return value != null;
    });
  }

  // ---------------------------------------------------------------------------
  // リセット・削除

  /// 図鑑に入っていないペット（新しく作った最初のたまごなど）を入れる。
  /// 足すものがなければ書き込まない。
  Future<void> _discoverExistingPets() async {
    final missing = await db.read((t) async {
      final found = await GrowthOps.readDiscoveries(t);
      final rows = await t.query(
        'pets',
        columns: ['species_id'],
        where: 'growth_stage IS NOT NULL',
      );
      return rows.any(
        (r) => !found.contains(DiscoveryKey.species(r['species_id'] as String)),
      );
    });
    if (!missing.value) return;
    await db.write(
      'discoverPets',
      (w) => GrowthOps.discoverExistingPets(
        w.txn,
        AppClock.now().toIso8601String(),
      ),
    );
  }

  @override
  Future<void> resetGameData() async {
    await db.resetGameData(
      defaultPetRow: GameDbReader.petRow(
        Pet.defaultPet,
        now: AppClock.now().toIso8601String(),
        fresh: true,
      ),
    );
    await _discoverExistingPets();
    // 歩数の記録もリセットする：健康データ用 DB の古い控えも残さない
    await GameDatabase.deleteOldHealthCopies(db.locations);
    // 公開版のころの控えも、初期化のあとに残さない
    await LegacyArchive.at(db.locations).delete();
    await reload();
  }

  @override
  Future<void> eraseHealthData() async {
    await db.eraseHealthData();
    await reload();
  }

  // ---------------------------------------------------------------------------
  // 新しい育成（Phase 2a・2b）

  @override
  bool get supportsGrowth => true;

  String get _nowIso => AppClock.now().toIso8601String();

  @override
  Future<bool> chooseBranch(String petId, String branch) => _write(
    'chooseBranch',
    (w) => GrowthOps.chooseBranch(w.txn, petId, branch, _nowIso),
  );

  @override
  Future<void> markEvolutionSeen(String petId) => _write(
    'evolutionSeen',
    (w) => GrowthOps.markEvolutionSeen(w.txn, petId, AppClock.now()),
  );

  @override
  Future<bool> touchPet() async => (await pat(null))?.gained ?? false;

  @override
  Future<PatOutcome?> pat(
    String? petId, {
    Personality? personality,
    bool shownAsleep = false,
    DateTime? clock,
    PetRest? rest,
  }) {
    final now = AppClock.now();
    // 上限に届いたあとも書き込む（続けてなでた回数・機嫌を残すため）
    return _write('pat', (w) async {
      final id = petId ?? await GrowthOps.partnerId(w.txn);
      if (id == null) return null;
      return GrowthOps.pat(
        w.txn,
        id,
        today: GameDatabase.dateString(now),
        now: now,
        personality: personality,
        shownAsleep: shownAsleep,
        clock: clock,
        rest: rest,
      );
    });
  }

  @override
  Future<WarmOutcome> warmEgg(String petId) {
    final now = AppClock.now();
    return _write(
      'warmEgg',
      (w) => GrowthOps.warm(
        w.txn,
        petId,
        today: GameDatabase.dateString(now),
        now: now,
      ),
    );
  }

  @override
  Future<void> wakePet(String petId) =>
      _write('wakePet', (w) => RestOps.cheerUp(w.txn, petId, AppClock.now()));

  @override
  Future<void> debugRest() => _write(
    'debugRest',
    (w) => w.txn.rawUpdate(
      'UPDATE pets SET awake_at = NULL, woke_at = NULL, last_fed_at = NULL, '
      'full_tries = 0, full_at = NULL WHERE is_partner = 1',
    ),
  );

  @override
  Future<void> debugCalmPet(String? petId) => _write('debugCalm', (w) async {
    final id = petId ?? await GrowthOps.partnerId(w.txn);
    if (id != null) await GrowthOps.calmDown(w.txn, id);
  });

  @override
  Future<String?> adoptEgg(
    String speciesId,
    String name, {
    bool includeCandidates = false,
  }) => _write(
    'adoptEgg',
    (w) => GrowthOps.adoptEgg(
      w.txn,
      speciesId: speciesId,
      name: PetName.normalize(name),
      newId: 'pet_${GameDatabase.newId()}',
      nowIso: _nowIso,
      // 公開前の種族は、本番ビルドではどこから呼ばれても迎えられない
      includeCandidates: includeCandidates && BuildFlags.devTools,
    ),
  );

  @override
  Future<bool> setPartner(String petId) => _write(
    'setPartner',
    (w) => GrowthOps.setPartner(w.txn, petId, now: AppClock.now()),
  );

  @override
  Future<PetCareBlock?> sendToIsland(String petId) => _write(
    'sendToIsland',
    (w) => PetCareOps.sendToIsland(w.txn, petId, AppClock.now()),
  );

  @override
  Future<PetCareBlock?> welcomeBack(String petId) => _write(
    'welcomeBack',
    (w) => PetCareOps.welcomeBack(w.txn, petId, AppClock.now()),
  );

  @override
  Future<bool> playedBeforeDailyRule() async => (await db.read((t) async {
    final from = (await GameDbReader.readMeta(t))['daily_rule_from'] as String?;
    final health = await GameDbReader.readHealthMeta(t);
    final start = health['ledger_start_date'] as String?;
    if (from == null || start == null) return false;
    // 公開版（1.x）から直接更新した人は、歩数の記録が更新した日から始まるので、
    // 引き継いだ合計歩数があるかで見分ける（報告書 134）
    return start.compareTo(from) < 0 ||
        (health['legacy_lifetime_steps'] as int) > 0;
  })).value;

  @override
  Future<List<StepDayRecord>> stepDays(String from, String to) async {
    final r = await db.read((t) async {
      final rested = {
        for (final r in await t.query('rest_days')) r['local_date'] as String,
      };
      final rows = {
        for (final d in await GrowthOps.readStepDays(t, from: from, to: to))
          d['local_date'] as String: d,
      };
      final start =
          (await GameDbReader.readHealthMeta(t))['ledger_start_date']
              as String?;
      final today = GameDatabase.dateString(AppClock.now());
      return [
        for (var d = from; d.compareTo(to) <= 0; d = addDays(d, 1))
          if (rows[d] case final row?)
            StepDayRecord(
              date: d,
              steps: row['steps'] as int?,
              maxSteps: row['max_steps'] as int,
              status: row['status'] as String,
              rested: rested.contains(d),
            )
          // 開かなかった日（遊び始める前の日・これからの日は入れない）
          else if (rested.contains(d) ||
              (start != null &&
                  d.compareTo(start) >= 0 &&
                  d.compareTo(today) < 0))
            StepDayRecord(
              date: d,
              steps: null,
              maxSteps: 0,
              status: StepDayRecord.unopened,
              rested: rested.contains(d),
            ),
      ];
    });
    return r.value;
  }

  // ---------------------------------------------------------------------------
  // デバッグ用（開発用データでだけ呼ぶ。ヘルスケア・Health Connect には書き込まない）

  /// 仮想の歩数：育成エネルギーの記録（source = bonus）を足して反映する
  @override
  Future<void> debugAddEnergy(int amount) => _write('debugEnergy', (w) async {
    final id = await GrowthOps.partnerId(w.txn);
    if (id == null) return;
    await w.txn.insert('$_h.energy_grants', {
      'pet_id': id,
      'local_date': null,
      'source': 'bonus',
      'amount': amount,
      'created_at': _nowIso,
    });
    await GrowthOps.applyEnergy(w.txn, _nowIso);
  });

  /// 段階を直接決める（確認用。エネルギーはその段階のしきい値にそろえる）
  @override
  Future<void> debugSetGrowth(GrowthStage stage, String? branch) =>
      _write('debugGrowth', (w) async {
        final id = await GrowthOps.partnerId(w.txn);
        if (id == null) return;
        final adult = stage.index >= GrowthStage.adult.index;
        final pet = (await w.txn.query(
          'pets',
          columns: ['species_id'],
          where: 'id = ?',
          whereArgs: [id],
        )).first;
        await w.txn.update(
          'pets',
          {
            'growth_stage': stage.name,
            'branch': adult ? (branch ?? 'genki') : null,
            'energy': GrowthConfig.of(
              pet['species_id'] as String,
            ).threshold(stage),
            'stage_seen': stage.name,
            'stage': GrowthRules.toLegacyStage(stage),
            'satiety_at': AppClock.now().toUtc().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      });

  @override
  Future<void> debugSetAffinity(int affinity) =>
      _write('debugAffinity', (w) async {
        await w.txn.rawUpdate(
          'UPDATE pets SET affinity = ? WHERE is_partner = 1',
          [max(0, affinity)],
        );
      });

  @override
  Future<void> markIslandSeen() =>
      _write('islandSeen', (w) => IslandOps.markSeen(w.txn));

  @override
  Future<void> markFindsNotified({
    Iterable<(String, int)> finds = const [],
    Iterable<String> areas = const [],
  }) => _write(
    'findsNotified',
    (w) => IslandOps.markNotified(w.txn, finds: finds, areas: areas),
  );

  @override
  Future<void> markBondMaxSeen(List<String> petIds) =>
      _write('bondMaxSeen', (w) => GrowthOps.markBondMaxSeen(w.txn, petIds));

  @override
  Future<IslandClaim> claimIslandFinds() =>
      _write('islandClaim', (w) => IslandOps.claim(w.txn, _nowIso));

  @override
  Future<IslandUseResult?> useIslandItem(String itemId, String petId) => _write(
    'islandUse',
    (w) => IslandOps.useItem(w.txn, itemId, petId, now: AppClock.now()),
  );

  @override
  Future<ItemUseResult> useSpecialItem(
    String itemId, {
    required bool stepsConfirmed,
  }) => _write('useItem', (w) {
    final now = AppClock.now();
    return ItemOps.use(
      w.txn,
      itemId,
      today: GameDatabase.dateString(now),
      stepsConfirmed: stepsConfirmed,
      now: now,
    );
  });

  @override
  Future<void> markBoostEndsSeen() =>
      _write('boostSeen', (w) => ItemOps.markEndSeen(w.txn));

  @override
  Future<void> markAchievementsSeen() =>
      _write('achievementSeen', (w) => AchievementOps.markSeen(w.txn));

  @override
  Future<void> markCollectionSeen(Iterable<String> keys) =>
      _write('collectionSeen', (w) => CollectionOps.markSeen(w.txn, keys));

  @override
  Future<void> debugResetAchievements() =>
      _write('debugAchievements', (w) => w.txn.delete('achievements'));

  @override
  Future<void> debugSetBestStreak(int days) => _write(
    'debugBestStreak',
    (w) => w.txn.update('streak', {'best_streak': days}),
  );

  @override
  Future<void> debugSetSatiety(int value, {String? petId}) => _write(
    'debugSatiety',
    (w) => w.txn.update(
      'pets',
      {
        'satiety': value.clamp(0, Satiety.max).toDouble(),
        'satiety_at': AppClock.now().toUtc().toIso8601String(),
      },
      where: petId == null ? 'is_partner = 1' : 'id = ?',
      whereArgs: petId == null ? null : [petId],
    ),
  );

  @override
  Future<void> debugPassTime(Duration d) => _write('debugPassTime', (w) async {
    for (final r in await w.txn.query(
      'pets',
      columns: [
        'id',
        'last_fed_at',
        'satiety_at',
        'woke_at',
        'awake_at',
        'full_at',
        'pat_at',
      ],
    )) {
      String? back(Object? v) =>
          DateTime.tryParse(v as String? ?? '')?.subtract(d).toIso8601String();
      await w.txn.update(
        'pets',
        {
          'last_fed_at': back(r['last_fed_at']),
          'satiety_at': back(r['satiety_at']),
          'woke_at': back(r['woke_at']),
          'awake_at': back(r['awake_at']),
          'full_at': back(r['full_at']),
          'pat_at': back(r['pat_at']),
        },
        where: 'id = ?',
        whereArgs: [r['id']],
      );
    }
  });

  @override
  Future<void> debugAddSpecialItem(String id, int n) =>
      _write('debugSpecialItem', (w) => ItemOps.addItem(w.txn, id, n));

  /// 実際に歩いた扱い（source = measured・今日）の記録を足して反映する。
  /// 開発用データの DB にだけ書く（健康データ・ヘルスケアには書かない）。
  /// 探索ポイント・ブーストが、ふつうに歩いたときと同じ道筋で動くのを確かめるため
  @override
  Future<void> debugWalk(int steps) => _write('debugWalk', (w) async {
    final id = await GrowthOps.partnerId(w.txn);
    if (id == null || steps <= 0) return;
    await w.txn.insert('$_h.energy_grants', {
      'pet_id': id,
      'local_date': GameDatabase.dateString(AppClock.now()),
      'source': 'measured',
      'amount': steps,
      'created_at': _nowIso,
    });
    await GrowthOps.applyEnergy(w.txn, _nowIso);
  });

  @override
  Future<void> debugEndBoosts() => _write(
    'debugEndBoosts',
    (w) => w.txn.rawUpdate(
      'UPDATE item_boosts SET ended_at = ? WHERE ended_at IS NULL',
      [_nowIso],
    ),
  );

  @override
  Future<bool> touchResident(String petId) async =>
      (await pat(petId))?.gained ?? false;

  @override
  Future<int> debugExploreDays(
    int days,
    int steps, {
    bool events = false,
    bool gifts = false,
    bool always = false,
  }) => _write('debugIslandExplore', (w) {
    final today = GameDatabase.dateString(AppClock.now());
    return IslandOps.settleFinds(
      w.txn,
      today: today,
      nowIso: _nowIso,
      stepsByDate: {
        for (var i = 0; i < days.clamp(1, IslandOps.settleDays); i++)
          IslandOps.shiftDate(today, -i): steps,
      },
      currentAreas: true,
      eventChance: events ? 1 : IslandBalance.eventChance,
      giftChance: gifts ? 1 : IslandBalance.specialFindChance,
      baseFind: always ? 1 : null,
    );
  });

  @override
  Future<void> debugAddIslandItem(String id, int n) => _write(
    'debugIslandItem',
    (w) async {
      await IslandOps.addItem(w.txn, id, n);
      await GrowthOps.discover(w.txn, IslandCatalog.discoveryKey(id), _nowIso);
    },
  );

  @override
  Future<void> debugClearIslandFinds() =>
      _write('debugIslandClearFinds', (w) => w.txn.delete('island_finds'));

  @override
  Future<void> debugAddResident(String speciesId) =>
      _write('debugResident', (w) async {
        final species = SpeciesCatalog.byId(speciesId);
        await w.txn.insert('pets', {
          'id': 'pet_${GameDatabase.newId()}',
          'species_id': speciesId,
          'nickname': species.defaultName,
          'stage': 'stage3',
          'exp': 0,
          'form': 'normal',
          'is_partner': 0,
          'created_at': _nowIso,
          'updated_at': _nowIso,
          'growth_stage': GrowthStage.adult.name,
          'stage_seen': GrowthStage.adult.name,
          'branch': species.branches.isEmpty ? null : species.branches.first.id,
          'energy': species.growth.adult,
          'affinity': 0,
        });
        await GrowthOps.discoverExistingPets(w.txn, _nowIso);
      });

  @override
  Future<void> debugAddIslandPoints(int n) => _write(
    'debugIslandPoints',
    (w) => IslandOps.addPoints(w.txn, n, _nowIso),
  );

  @override
  Future<void> debugUnlockArea(String? areaId) =>
      _write('debugIslandUnlock', (w) async {
        for (final a in IslandCatalog.areas) {
          if (a.points > 0 && (areaId == null || a.id == areaId)) {
            await IslandOps.unlock(w.txn, a.id, _nowIso);
          }
        }
      });

  @override
  Future<void> debugResetIsland() => _write('debugIslandReset', (w) async {
    await w.txn.delete('island_areas');
    await w.txn.update('meta', {'island_points': 0});
  });

  @override
  Future<void> debugSetSpecies(String speciesId) =>
      _write('debugSpecies', (w) async {
        await w.txn.rawUpdate(
          'UPDATE pets SET species_id = ?, branch = CASE WHEN branch IS NULL '
          'THEN NULL ELSE ? END WHERE is_partner = 1',
          [speciesId, _firstBranch(speciesId)],
        );
      });

  static String _firstBranch(String speciesId) =>
      SpeciesCatalog.byId(speciesId).branches.first.id;

  // ---------------------------------------------------------------------------
  // デバッグ用

  @override
  Future<void> debugAddExp(int amount) => _write('debugAddExp', (w) async {
    final pet = await _pet(w.txn);
    await _savePet(
      w.txn,
      pet.copyWith(exp: pet.exp + amount),
      AppClock.now().toIso8601String(),
    );
  });

  @override
  Future<void> debugAddFood(String foodId) =>
      _write('debugAddFood', (w) => _addItem(w.txn, foodId, 1));

  @override
  Future<void> debugSetForm(PetForm form) => _write('debugSetForm', (w) async {
    final now = AppClock.now();
    final pet = await _pet(w.txn);
    await _savePet(
      w.txn,
      pet.copyWith(
        form: form,
        formUntilDate: now.add(FeedRules.formDuration).toIso8601String(),
      ),
      now.toIso8601String(),
    );
    if (form != PetForm.normal) {
      await CollectionOps.charge(
        w.txn,
        pet.id,
        wasActive: pet.isTransformed && !pet.isFormExpired,
        now: now,
      );
    }
  });

  @override
  Future<void> debugClearForm() => _write('debugClearForm', (w) async {
    await _savePet(
      w.txn,
      (await _pet(w.txn)).clearForm(),
      AppClock.now().toIso8601String(),
    );
  });

  @override
  Future<void> debugResetTodayRewards() =>
      _write('debugResetRewards', (w) async {
        await w.txn.delete(
          'grants',
          where: "kind = 'reward' AND local_date = ?",
          whereArgs: [GameDatabase.dateString(AppClock.now())],
        );
      });

  /// テスト・確認用：保存されている連続記録
  Future<StreakState> debugReadStreak() async =>
      (await db.read(GameDbReader.readStreak)).value;
}
