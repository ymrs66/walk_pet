import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../core/clock.dart';
import '../../domain/services/feed_rules.dart';
import '../../domain/services/pet_name.dart';
import '../../domain/services/streak_service.dart';
import '../../domain/services/ad_policy.dart';
import '../db/game_database.dart';
import '../db/game_db_reader.dart';
import '../models/daily_reward_state.dart';
import '../models/food.dart';
import '../models/inventory_item.dart';
import '../models/pet.dart';
import '../models/step_state.dart';
import '../models/streak_state.dart';
import '../repositories/health_repository.dart';
import 'game_store.dart';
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
  DbGameStore._(this.db, this._random);

  /// [db] は移行済みであること
  static Future<DbGameStore> open(GameDatabase db, {Random? random}) async {
    final store = DbGameStore._(db, random ?? Random());
    final r = await db.read(store._readSnapshot);
    store._gate.accept(r.revision);
    store._snapshot = r.value.withRevision(r.revision);
    return store;
  }

  final GameDatabase db;
  final Random _random;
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
    await t.update(
      'pets',
      {
        'nickname': pet.name,
        'exp': pet.exp,
        'stage': pet.stage.name,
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

  static Future<void> _addItem(Transaction t, String foodId, int n) async {
    final updated = await t.rawUpdate(
      'UPDATE inventory SET count = count + ? WHERE item_id = ?',
      [n, foodId],
    );
    if (updated == 0) {
      await t.insert('inventory', {'item_id': foodId, 'count': n});
    }
  }

  @override
  Future<bool> expireFormIfNeeded() async {
    final pet = _snapshot.pet;
    // 変身していない・期限前なら書き込まない（同期のたびに版を進めない）
    if (!pet.isTransformed || !pet.isFormExpired) return false;
    return _write('expireForm', (w) async {
      final current = await _pet(w.txn);
      if (!current.isTransformed || !current.isFormExpired) return false;
      await _savePet(
        w.txn,
        current.clearForm(),
        AppClock.now().toIso8601String(),
      );
      return true;
    });
  }

  @override
  Future<bool> feed(String foodId) async {
    final food = findFoodById(foodId);
    if (food == null) return false;
    return _write('feed', (w) async {
      final t = w.txn;
      final now = AppClock.now();
      final have = await t.query(
        'inventory',
        where: 'item_id = ? AND count > 0',
        whereArgs: [foodId],
      );
      if (have.isEmpty) return false;
      final updated = FeedRules.apply(await _pet(t), food, now, _random);
      if (updated == null) return false;
      await _savePet(t, updated, now.toIso8601String(), lastFedAt: now);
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
      return true;
    });
  }

  @override
  Future<String> rename(String input) async {
    final name = PetName.normalize(input);
    await _write('rename', (w) async {
      final pet = await _pet(w.txn);
      await _savePet(
        w.txn,
        pet.renamed(name),
        AppClock.now().toIso8601String(),
      );
    });
    return name;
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

  @override
  Future<List<StreakBonus>> updateStreak(int todaySteps, String date) async {
    final now = AppClock.now();
    if (date != GameDatabase.dateString(now)) return const [];
    return _write('streak', (w) async {
      final t = w.txn;
      final row = (await t.query('streak')).first;
      var run = row['run_id'] as int;
      final current = await GameDbReader.readStreak(t);
      final updated = StreakService.updateStreak(current, todaySteps, date);
      if (updated.lastSuccessDate != current.lastSuccessDate ||
          updated.currentStreak != current.currentStreak) {
        // 連続が途切れて 1 からやり直す → 新しい回（ボーナスの受け取り済みも新しく数える）
        if (updated.currentStreak != current.currentStreak + 1) run++;
        await t.update('streak', {
          'run_id': run,
          'current_streak': updated.currentStreak,
          'last_success_date': updated.lastSuccessDate,
        });
        w.checkpoint('streak');
      }
      final state = await GameDbReader.readStreak(t);
      final granted = <StreakBonus>[];
      for (final bonus in StreakService.checkBonus(state).bonuses) {
        final day = bonus == StreakBonus.day3 ? 3 : 7;
        final inserted = await w.insertOrIgnore('grants', {
          'grant_id': GameDbReader.streakGrantId(run, day),
          'kind': 'streak',
          'item_id': 'kinomi',
          'amount': 1,
          'local_date': date,
          'created_at': now.toIso8601String(),
        });
        if (!inserted) continue;
        w.checkpoint('bonus');
        await _addItem(t, 'kinomi', 1); // きのみ 1 個
        granted.add(bonus);
      }
      return granted;
    });
  }

  @override
  Future<AdGrantResult> grantAdReward({
    required String sessionId,
    required String foodId,
    String placement = 'inventory',
  }) async {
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
      final countDate =
          shown.isEmpty ? today : shown.first['local_date'] as String;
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
      await _addItem(t, foodId, 1);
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
      await w.txn.insert(
        'ad_events',
        {
          'session_id': sessionId,
          'format': format,
          'placement': placement,
          'event': event,
          'local_date': GameDatabase.dateString(now),
          'created_at': now.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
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
      return AdHistoryStats(
        interstitialsToday: count.first['n'] as int,
        lastFullScreenAt: last.isEmpty
            ? null
            : DateTime.parse(last.first['created_at'] as String),
      );
    });
    return r.value;
  }

  // ---------------------------------------------------------------------------
  // 歩数台帳

  @override
  Future<void> recordSteps(StepState steps, HealthRepository health) async {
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
    await _write(
      'recordSteps',
      (w) => StepLedger.record(w, steps.date, value, now: now, window: window),
    );
  }

  @override
  Future<void> backfillSteps(HealthRepository health) async {
    final now = AppClock.now();
    final plan = (await db.read((t) => StepLedger.plan(t, now))).value;
    for (final item in plan) {
      final value = await health.getStepsInRange(
        item.window.start,
        item.window.end,
      );
      await _write(
        'backfill',
        (w) => StepLedger.record(
          w,
          item.date,
          value,
          now: now,
          window: item.window,
        ),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // リセット・削除

  @override
  Future<void> resetGameData() async {
    await db.resetGameData(
      defaultPetRow: GameDbReader.petRow(
        Pet.defaultPet,
        now: AppClock.now().toIso8601String(),
      ),
    );
    // 歩数の記録もリセットする：健康データ用 DB の古い控えも残さない
    await GameDatabase.deleteOldHealthCopies(db.locations);
    await reload();
  }

  @override
  Future<void> eraseHealthData() async {
    await db.eraseHealthData();
    await reload();
  }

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
