import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/clock.dart';
import '../../domain/services/rewarded_ad_limiter.dart';
import '../datasources/local_datasource.dart';
import '../models/daily_reward_state.dart';
import '../models/pet.dart';
import '../models/streak_state.dart';
import 'db_schema.dart';
import 'game_database.dart';
import 'game_db_reader.dart';

/// 旧データの保存キー（v1.0.3 と Phase 1a は同じ形）。Phase 1a で増えたのは
/// 控え（`backup_v1_*`）・退避（`corrupt_*`）・広告の回数（`rewarded_ad_*`）だけ。
class LegacyKeys {
  /// 移行が成功した印（補助。正は DB の meta）
  static const schemaVersion = 'save_schema_version';
  static const migratedAt = 'save_migrated_at';

  /// 健康データに当たる旧キー（累計歩数・その日の歩数）
  static const healthKeys = [
    'lifetime_steps_total',
    'daily_step_snapshot_date',
    'daily_step_snapshot_value',
  ];
}

/// 旧データ（SharedPreferences）のうち、健康データに当たるキーを消す（プライバシーのための削除）。
/// 控え（`backup_v1_*`）・壊れた値の退避（`corrupt_*`）にある同じキーも消す。
class LegacyHealthKeys {
  static Future<void> erase(SharedPreferences prefs) async {
    for (final k in LegacyKeys.healthKeys) {
      await prefs.remove(k);
      await prefs.remove('${LocalDatasource.legacyBackupPrefix}$k');
      await prefs.remove('${LocalDatasource.corruptPrefix}$k');
    }
  }
}

/// 旧累計歩数の引き継ぎ方（報告書63 §3）
class LegacyStepCarry {
  const LegacyStepCarry({required this.legacyLifetime, this.todayCounted = 0});

  /// 旧データから引き継ぐ累計（台帳とは別に持つ）
  final int legacyLifetime;

  /// 今日の分として台帳に入れる歩数（旧データのスナップショットが今日のものだったとき）
  final int todayCounted;

  int get total => legacyLifetime + todayCounted;

  /// 旧コード（`GameRepository.updateStepSnapshot`）の数え方に合わせる：
  /// - 累計（`lifetime_steps_total`）には、スナップショットの日の歩数は**まだ入っていない**。
  ///   日付が変わった最初の同期で、スナップショットの値が累計に足される。
  /// - スナップショットの日付が今日 → 累計はそのまま、今日の分はスナップショットの値から台帳で数える。
  /// - 今日より前 → 旧コードが次の同期で足すはずだった分（スナップショットの値）を累計に足す。
  ///   その日は台帳を始める日より前なので、台帳では取得しない（二重にならない）。
  /// - 今日より後（端末の時刻が戻っている）→ 旧コードもその値を足さずに上書きするため、足さない。
  /// - なし・壊れている → 累計だけ（旧コードも、日付が読めないスナップショットは上書きして捨てる）。
  static LegacyStepCarry compute({
    required int lifetime,
    required String? snapshotDate,
    required int snapshotValue,
    required String today,
  }) {
    if (snapshotDate == null) return LegacyStepCarry(legacyLifetime: lifetime);
    final c = snapshotDate.compareTo(today);
    if (c == 0) {
      return LegacyStepCarry(legacyLifetime: lifetime, todayCounted: snapshotValue);
    }
    if (c < 0) return LegacyStepCarry(legacyLifetime: lifetime + snapshotValue);
    return LegacyStepCarry(legacyLifetime: lifetime);
  }
}

/// 旧データの読み取り結果（移行の入力）。読むだけで、旧データは変更しない
/// （壊れた値の退避 `corrupt_*` の追加だけは Phase 1a と同じく行われる）。
class LegacySnapshot {
  LegacySnapshot._({
    required this.pet,
    required this.inventory,
    required this.rewardState,
    required this.streak,
    required this.lastFedAt,
    required this.carry,
    required this.adDate,
    required this.adCount,
    required this.issues,
  });

  final Pet pet;
  final Map<String, int> inventory;
  final DailyRewardState rewardState;
  final StreakState streak;
  final DateTime? lastFedAt;
  final LegacyStepCarry carry;
  final String? adDate;
  final int adCount;

  /// 壊れていたキー
  final Set<String> issues;

  /// 今のアプリ（Phase 1a）の読み込み処理で読む。壊れた値の扱いも同じ
  /// （＝移行の前後で、利用者に見えるデータが同じになる）。
  /// [now] は移行の処理と同じ時刻を渡す（0 時をまたいでも、同じ「今日」で判断するため）。
  static LegacySnapshot read(SharedPreferences prefs, {DateTime? now}) {
    final ds = LocalDatasource(prefs);
    final today = GameDatabase.dateString(now ?? AppClock.now());
    final inventory = <String, int>{};
    for (final item in ds.loadInventory()) {
      if (item.count <= 0) continue;
      inventory[item.foodId] = (inventory[item.foodId] ?? 0) + item.count;
    }
    final carry = LegacyStepCarry.compute(
      lifetime: ds.loadLifetimeSteps(),
      snapshotDate: ds.loadSnapshotDate(),
      snapshotValue: ds.loadSnapshotValue(),
      today: today,
    );
    final adDateRaw = prefs.get(RewardedAdLimiter.dateKey);
    final adCountRaw = prefs.get(RewardedAdLimiter.countKey);
    final adDate = (adDateRaw is String &&
            RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(adDateRaw) &&
            DateTime.tryParse(adDateRaw) != null)
        ? adDateRaw
        : null;
    final adCount = (adDate != null && adCountRaw is int && adCountRaw > 0)
        ? adCountRaw
        : 0;
    return LegacySnapshot._(
      pet: ds.loadPet(),
      inventory: inventory,
      rewardState: ds.loadRewardState(),
      streak: ds.loadStreak(),
      lastFedAt: ds.loadLastFedAt(),
      carry: carry,
      adDate: adDate,
      adCount: adCount,
      issues: ds.loadIssues,
    );
  }
}

/// 移行の検証で一致しなかった（トランザクションはロールバックされる）
class MigrationVerificationError implements Exception {
  MigrationVerificationError(this.message);
  final String message;
  @override
  String toString() => 'MigrationVerificationError: $message';
}

enum MigrationOutcome { migrated, alreadyDone }

/// 旧データ（v1.0.3・Phase 1a）→ SQLite の移行（Phase 1b 1b-3、報告書63）。
///
/// - 全体を 1 つのトランザクションで行い、**コミットの前に**内容を検証する。
///   途中で失敗したら何も書かれない（部分的に移行したデータは残らない）。
/// - 旧データ（SharedPreferences）は消さない・変えない。
/// - 移行済み（DB の meta が 'done'）なら何もしない。何回呼んでも結果は同じ。
class LegacyMigrator {
  LegacyMigrator(this.db, this.prefs);
  final GameDatabase db;
  final SharedPreferences prefs;

  static const _h = DbSchema.healthAlias;

  Future<MigrationOutcome> migrate() async {
    if (await db.isMigrated()) {
      await markMigrated(prefs);
      return MigrationOutcome.alreadyDone;
    }
    // 時刻は 1 回だけ取る（旧データの読み取りと移行で「今日」がずれないように）
    final now = AppClock.now();
    final legacy = LegacySnapshot.read(prefs, now: now);
    final nowIso = now.toIso8601String();
    final today = GameDatabase.dateString(now);

    await db.write('migrate', (w) async {
      final t = w.txn;
      // 0. 移行前の DB に何か残っていても使わない（部分的なデータを使わない）
      for (final table in [...DbSchema.gameDataTables, 'ad_events']) {
        await t.delete(table);
      }
      await t.update('meta', {'island_points': 0});
      for (final table in ['step_days', 'step_windows', 'energy_grants']) {
        await t.delete('$_h.$table');
      }

      // 1. ペット（最後に食べた時刻も同じ行に）
      await t.insert('pets',
          GameDbReader.petRow(legacy.pet, now: nowIso, lastFedAt: legacy.lastFedAt));
      w.checkpoint('pet');

      // 2. もちもの
      for (final e in legacy.inventory.entries) {
        await t.insert('inventory', {'item_id': e.key, 'count': e.value});
      }
      w.checkpoint('inventory');

      // 3. 今日受け取ったおみやげ（旧データも日付が変われば受け取り直せたため、今日の分だけ）
      if (legacy.rewardState.date == today) {
        for (final id in legacy.rewardState.claimedRewardIds.toSet()) {
          await t.insert('grants', {
            'grant_id': GameDbReader.rewardGrantId(today, id),
            'kind': 'reward',
            'item_id': id,
            'local_date': today,
            'created_at': nowIso,
          });
        }
      }

      // 4. 連続記録とボーナスの受け取り済み（連続の番号 run_id = 1 から）
      final s = legacy.streak;
      await t.insert('streak', {
        'id': 1,
        'run_id': 1,
        'current_streak': s.currentStreak,
        'last_success_date': s.lastSuccessDate,
      });
      for (final day in [if (s.bonusClaimed3) 3, if (s.bonusClaimed7) 7]) {
        await t.insert('grants', {
          'grant_id': GameDbReader.streakGrantId(1, day),
          'kind': 'streak',
          'item_id': 'kinomi',
          'local_date': s.lastSuccessDate.isEmpty ? null : s.lastSuccessDate,
          'created_at': nowIso,
        });
      }
      w.checkpoint('streak');

      // 5. リワード広告の回数（Phase 1a のみ。移行した日に回数が戻らないように）
      if (legacy.adDate != null) {
        for (var i = 1; i <= legacy.adCount; i++) {
          await t.insert('ad_events', {
            'session_id': 'legacy:${legacy.adDate}:$i',
            'format': 'rewarded',
            'placement': 'legacy',
            'event': 'rewarded',
            'local_date': legacy.adDate,
            'created_at': nowIso,
          });
        }
      }

      // 6. 健康データ（健康データ用 DB）：旧累計・今日の分・エネルギーの記録
      final c = legacy.carry;
      await t.update('$_h.health_meta', {
        'ledger_start_date': today,
        'legacy_lifetime_steps': c.legacyLifetime,
        'reset_reason': null,
      });
      if (c.todayCounted > 0) {
        await t.insert('$_h.step_days', {
          'local_date': today,
          'steps': c.todayCounted,
          'max_steps': c.todayCounted,
          'counted_steps': c.todayCounted,
          'energy_applied': c.todayCounted,
          'status': 'open',
          'origin': 'legacy',
          'utc_offset_min': now.timeZoneOffset.inMinutes,
        });
      }
      for (final (date, amount) in [(null, c.legacyLifetime), (today, c.todayCounted)]) {
        if (amount <= 0) continue;
        await t.insert('$_h.energy_grants', {
          'pet_id': legacy.pet.id,
          'local_date': date,
          'source': 'legacy',
          'amount': amount,
          'created_at': nowIso,
        });
      }
      w.checkpoint('health');

      // 7. コミットの前に検証する（一致しなければ例外 → ロールバック）
      await _verify(t, legacy, today);
      w.checkpoint('verified');

      // 8. 移行完了の印（正）
      await t.update('meta', {
        'migration_state': 'done',
        'migrated_from': 'v1',
        'migrated_at': nowIso,
        'max_seen_date': today,
        'ledger_synced_through': c.todayCounted > 0 ? today : null,
      });
    });

    // 9. 補助の印（DB を読めないときに、移行が成功したことがあるかの判断材料にする）
    await markMigrated(prefs);
    return MigrationOutcome.migrated;
  }

  /// 移行が成功した印（補助）。付いていれば何もしない
  static Future<void> markMigrated(SharedPreferences prefs) async {
    if (prefs.getInt(LegacyKeys.schemaVersion) != 2) {
      await prefs.setInt(LegacyKeys.schemaVersion, 2);
      await prefs.setString(
          LegacyKeys.migratedAt, AppClock.now().toIso8601String());
    }
  }

  /// テスト用：検証の直前に DB の内容を壊す（検証で止まることを確かめる）
  @visibleForTesting
  static Future<void> Function(Transaction t)? debugBeforeVerify;

  static Future<void> _verify(
      Transaction t, LegacySnapshot legacy, String today) async {
    final hook = debugBeforeVerify;
    if (hook != null) await hook(t);
    void check(bool ok, String what) {
      if (!ok) throw MigrationVerificationError(what);
    }

    final pet = await GameDbReader.readPet(t);
    final p = legacy.pet;
    check(
        pet != null &&
            pet.id == p.id &&
            pet.name == p.name &&
            pet.exp == p.exp &&
            pet.stage == p.stage &&
            pet.form == p.form &&
            pet.formUntilDate == p.formUntilDate,
        'ペット');
    check(await GameDbReader.readLastFedAt(t) == legacy.lastFedAt, '最後に食べた時刻');

    final inv = await GameDbReader.readInventory(t);
    check(inv.length == legacy.inventory.length &&
        legacy.inventory.entries.every((e) => inv[e.key] == e.value), 'もちもの');

    final claims = await GameDbReader.readRewardClaims(t, today);
    final expectedClaims = legacy.rewardState.date == today
        ? legacy.rewardState.claimedRewardIds.toSet()
        : <String>{};
    check(claims.length == expectedClaims.length && claims.containsAll(expectedClaims),
        '今日のおみやげ');

    final s = await GameDbReader.readStreak(t);
    final ls = legacy.streak;
    check(
        s.currentStreak == ls.currentStreak &&
            s.lastSuccessDate == ls.lastSuccessDate &&
            s.bonusClaimed3 == ls.bonusClaimed3 &&
            s.bonusClaimed7 == ls.bonusClaimed7,
        '連続記録');

    if (legacy.adDate != null) {
      check(await GameDbReader.readAdRewardCount(t, legacy.adDate!) == legacy.adCount,
          '広告の回数');
    }
    check(await GameDbReader.readCumulativeSteps(t) == legacy.carry.total, '累計歩数');
    check(await GameDbReader.readEnergyTotal(t) == legacy.carry.total, 'エネルギーの記録');
  }
}
