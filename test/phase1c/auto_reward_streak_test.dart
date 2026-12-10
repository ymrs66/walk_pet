// Phase 1c：おみやげの自動付与・開かなかった日の補完・やさしい連続記録・おやすみ券。
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/domain/services/streak_service.dart';
import 'package:walk_pet/domain/services/walk_streak.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  group('WalkStreak（台帳から数え直す・純粋な関数）', () {
    WalkDay walk(int steps) => WalkDay(maxSteps: steps, hasValue: true);
    const failed = WalkDay(maxSteps: 0, hasValue: false);
    const anchor = WalkStreakAnchor(
      date: '2026-12-01',
      streak: 0,
      runStart: null,
    );

    WalkStreakResult run(
      Map<String, WalkDay> days,
      String today, {
      String ledgerStart = '2026-12-01',
      WalkStreakAnchor a = anchor,
    }) => WalkStreak.compute(
      anchor: a,
      days: days,
      ledgerStart: ledgerStart,
      today: today,
    );

    Map<String, WalkDay> range(String from, int n, WalkDay d) => {
      for (var i = 0; i < n; i++) addDays(from, i): d,
    };

    test('続けて歩く → 3 日・7 日のボーナス、7 日ごとにおやすみ券（上限 2 枚）', () {
      final r = run(range('2026-12-02', 21, walk(1500)), '2026-12-22');
      expect(r.streak, 21);
      expect(r.bonuses.map((b) => b.bonus), [
        StreakBonus.day3,
        StreakBonus.day7,
      ]);
      expect(r.bonuses.first.reachedDate, '2026-12-04');
      expect(r.bonuses.first.runStart, '2026-12-02');
      expect(r.tickets, 2, reason: '7・14・21 日目でもらうが上限 2 枚');
      expect(r.best, 21);
    });

    test('今日はまだ途中：届いていなくても途切れない', () {
      final r = run({
        ...range('2026-12-02', 3, walk(1200)),
        '2026-12-05': walk(300),
      }, '2026-12-05');
      expect(r.streak, 3);
    });

    test('取得に失敗した日は保留（途切れない）。保留の期間を過ぎたら歩かなかった日', () {
      final days = {
        ...range('2026-12-02', 2, walk(1200)),
        '2026-12-04': failed,
        '2026-12-05': walk(1200),
      };
      expect(run(days, '2026-12-06').streak, 3, reason: '失敗した日は数えないが途切れない');
      expect(
        run(days, '2026-12-13').streak,
        1,
        reason: '12/4 は 8 日以上たっても取れない → そこで途切れ、12/5 からの 1 日',
      );
      expect(
        run({...range('2026-12-02', 2, walk(1200))}, '2026-12-05').streak,
        2,
        reason: '記録のない日（取得前）も保留',
      );
    });

    test('歩数が足りない日：おやすみ券があれば連続を保つ（その日は数えない）、なければ 0 に戻る', () {
      final days = {
        ...range('2026-12-02', 7, walk(1500)),
        '2026-12-09': walk(200),
        '2026-12-10': walk(1500),
        '2026-12-11': walk(100),
      };
      final r = run(days, '2026-12-12');
      expect(r.restDays, ['2026-12-09']);
      expect(r.streak, 0, reason: '券を使い切った後の 12/11 で途切れる');
      expect(r.best, 8);
      expect(r.tickets, 0);
      final kept = run({...days}..remove('2026-12-11'), '2026-12-11');
      expect(kept.streak, 8);
    });

    test('台帳を始める前の日（機種変更・復元で記録がない）は保留', () {
      const a = WalkStreakAnchor(
        date: '2026-12-01',
        streak: 5,
        runStart: '2026-11-27',
      );
      final r = run(
        {'2026-12-05': walk(1500)},
        '2026-12-05',
        ledgerStart: '2026-12-05',
        a: a,
      );
      expect(r.streak, 6);
    });

    test('引き継ぎ：昨日・今日に成功していた連続だけ引き継ぐ（古い連続は 0 から）', () {
      final a = WalkStreakAnchor.fromLegacy(
        currentStreak: 4,
        lastSuccessDate: '2026-12-09',
        today: '2026-12-10',
      );
      expect((a.date, a.streak, a.runStart), ('2026-12-09', 4, '2026-12-06'));
      final old = WalkStreakAnchor.fromLegacy(
        currentStreak: 4,
        lastSuccessDate: '2026-12-01',
        today: '2026-12-10',
      );
      expect((old.date, old.streak), ('2026-12-09', 0));
    });
  });

  group('SQLite：自動付与・補完・連続記録', () {
    late FakeClock clock;
    late FakeHealthRepository health;
    late SharedPreferences prefs;
    late StorageLocations loc;
    late ProviderContainer c;

    Future<void> launch() async {
      try {
        await closeDbContainer(c);
      } catch (_) {}
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    Future<HomeSyncResult> sync([SyncReason r = SyncReason.launch]) =>
        c.read(gameActionsProvider).sync(r);
    GameStore store() => c.read(gameStoreProvider);
    GameDatabase db() => (store() as DbGameStore).db;
    int count(String id) => c
        .read(inventoryProvider)
        .where((i) => i.foodId == id)
        .fold(0, (s, i) => s + i.count);
    Future<int> grants(String kind) async =>
        (await db().reader.rawQuery(
              'SELECT COUNT(*) AS n FROM grants WHERE kind = ?',
              [kind],
            )).first['n']
            as int;

    /// [n] 日続けて、毎日アプリを開いて [steps] 歩
    Future<void> walkDays(int n, int steps) async {
      for (var i = 0; i < n; i++) {
        health.setSuccess(steps);
        await sync();
        clock.nextDay();
      }
    }

    Future<void> setUpWith([Map<String, Object> values = const {}]) async {
      prefs = await preparePrefs(values);
      loc = await tempLocations();
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    setUp(() async {
      clock = FakeClock(DateTime(2026, 12, 9, 9))..install();
      addTearDown(clock.uninstall);
      health = FakeHealthRepository(steps: 0);
    });

    test('同期で自動で付与する（受け取りボタン不要）・まとめて表示する', () async {
      await setUpWith();
      health.setSuccess(3500);
      await sync();
      expect((count('kinomi'), count('ninjin'), count('osakana')), (1, 1, 0));
      expect(c.read(rewardStateProvider).hasClaimed('ninjin'), isTrue);
      final s = await store().pendingSouvenirs();
      expect(s.items, {'kinomi': 1, 'ninjin': 1});
      expect(s.days, 1);
    });

    test('同じ日・同じ報酬は 1 回だけ。歩数が増えた分だけ追加で付与', () async {
      await setUpWith();
      health.setSuccess(1200);
      await sync();
      await sync(SyncReason.manual);
      health.setSuccess(5200);
      await sync(SyncReason.manual);
      await sync(SyncReason.manual);
      expect((count('kinomi'), count('ninjin'), count('osakana')), (1, 1, 1));
      expect(await grants('reward'), 3);
      expect(await c.read(gameActionsProvider).claimReward('kinomi'), isFalse);
    });

    test('開かなかった日の分も、次に開いたときまとめて付与（ダイアログは 1 回分）', () async {
      await setUpWith();
      health.setSuccess(100);
      await sync();
      final seen = await store().pendingSouvenirs();
      await store().markSouvenirsSeen(seen.upTo);
      clock.advance(const Duration(days: 3)); // 12/12
      health.history['2026-12-10'] = 3200;
      health.history['2026-12-11'] = 1200;
      health.setSuccess(0);
      await sync();
      expect((count('kinomi'), count('ninjin')), (2, 1));
      final s = await store().pendingSouvenirs();
      expect(s.items, {'kinomi': 2, 'ninjin': 1});
      expect(s.days, 2);
    });

    test('遅れて同期された歩数：前の日の分も後から付与（取り直しの期間内）', () async {
      await setUpWith();
      health.setSuccess(800);
      await sync();
      expect(count('kinomi'), 0);
      clock.nextDay();
      health.history['2026-12-09'] = 1500; // 腕時計の分が遅れて届いた
      health.setSuccess(0);
      await sync();
      expect(count('kinomi'), 1);
      final rows = await db().reader.query(
        'grants',
        where: "kind = 'reward'",
        columns: ['grant_id', 'local_date'],
      );
      expect(rows.single['local_date'], '2026-12-09');
    });

    test('取得に失敗した日は推測で付与しない。取れたら付与する', () async {
      await setUpWith();
      health.setSuccess(100);
      await sync();
      clock.advance(const Duration(days: 2)); // 12/11
      health.history['2026-12-10'] = 4000;
      health.failingDates.add('2026-12-10');
      await sync();
      expect(count('kinomi'), 0);
      expect(await stepDay(db(), '2026-12-10'), containsPair('steps', null));
      health.failingDates.clear();
      await sync(SyncReason.manual);
      expect((count('kinomi'), count('ninjin')), (1, 1));
    });

    test('歩数が後から減っても、付与した食材は取り上げない', () async {
      await setUpWith();
      health.setSuccess(3100);
      await sync();
      health.setSuccess(900); // 訂正で減った
      await sync(SyncReason.manual);
      expect((count('kinomi'), count('ninjin')), (1, 1));
      expect(c.read(rewardStateProvider).hasClaimed('ninjin'), isTrue);
    });

    test('端末の時刻を戻している間は付与も連続記録も変えない', () async {
      await setUpWith();
      health.setSuccess(100);
      await sync();
      clock.nextDay(); // 12/10
      await sync();
      clock.setTo(DateTime(2026, 12, 9, 20)); // 戻した
      health.setSuccess(6000);
      await sync(SyncReason.manual);
      expect(count('osakana'), 0);
      expect(c.read(streakProvider).currentStreak, 0);
      expect(count('kinomi'), 0);
      clock.setTo(DateTime(2026, 12, 10, 21)); // 正しい時刻
      health.setSuccess(1100);
      await sync(SyncReason.manual);
      // 戻した間に取得した 12/9 の歩数（ヘルスケアの 12/9 の値）は台帳に入り、
      // 正しい時刻に戻ってから、その日の分として 1 回だけ付与する
      expect((count('kinomi'), count('osakana')), (2, 1));
      await sync(SyncReason.manual);
      expect((count('kinomi'), count('osakana')), (2, 1));
    });

    test('付与の途中で強制終了：複数日分も「全部」か「何もなし」→ 再起動後に 1 回だけ', () async {
      await setUpWith();
      health.setSuccess(100);
      await sync();
      clock.advance(const Duration(days: 3));
      health.history['2026-12-10'] = 1200;
      health.history['2026-12-11'] = 1200;
      GameDatabase.debugCrashAt = 'settleWalks:rewards';
      try {
        await sync();
        fail('止まらなかった');
      } on SimulatedCrash {
        // 強制終了
      } finally {
        GameDatabase.debugCrashAt = null;
      }
      await launch();
      expect(count('kinomi'), 0);
      await sync();
      await sync(SyncReason.manual);
      expect(count('kinomi'), 2);
    });

    test('表示の途中で閉じても食材は失われず、次回もう一度表示する。表示したら出ない', () async {
      await setUpWith();
      health.setSuccess(1500);
      await sync();
      await launch(); // 表示する前に終了
      expect(count('kinomi'), 1);
      final s = await store().pendingSouvenirs();
      expect(s.items, {'kinomi': 1});
      await store().markSouvenirsSeen(s.upTo);
      await launch();
      expect((await store().pendingSouvenirs()).isEmpty, isTrue);
    });

    test('開かなかった日も連続記録に入る・3 日ボーナスは 1 回だけ', () async {
      await setUpWith();
      health.setSuccess(1500);
      await sync(); // 12/9
      clock.advance(const Duration(days: 3)); // 12/12
      health.history['2026-12-10'] = 1500;
      health.history['2026-12-11'] = 1500;
      health.setSuccess(1500);
      final r = await sync();
      expect(r.bonuses, [StreakBonus.day3]);
      expect(c.read(streakProvider).currentStreak, 4);
      await sync(SyncReason.manual);
      await launch();
      await sync();
      expect(await grants('streak'), 1);
      expect(count('kinomi'), 4 + 1, reason: '4 日分のおみやげ + ボーナス 1');
    });

    test('遅れた歩数で 2 つの連続がつながっても、ボーナスを二重に渡さない', () async {
      await setUpWith();
      await walkDays(2, 1500); // 12/9・12/10
      await walkDays(1, 300); // 12/11 足りない（券なし → 途切れる）
      await walkDays(3, 1500); // 12/12〜14 → 新しい連続で 3 日
      expect(await grants('streak'), 1);
      // 12/11 の分が遅れて届いた（7 日以内）→ 12/9〜14 の 6 日連続になる
      health.history['2026-12-11'] = 1600;
      clock.advance(const Duration(hours: 7));
      health.setSuccess(1500);
      await sync(SyncReason.manual);
      expect(c.read(streakProvider).currentStreak, 7);
      expect(await grants('streak'), 2, reason: '3 日はもう受け取り済み、7 日だけ新しく');
    });

    test('おやすみ券：7 日続けると 1 枚。歩けない日に自動で使い、連続を保つ（再起動後も）', () async {
      await setUpWith();
      await walkDays(7, 1500); // 12/9〜15
      health.setSuccess(0);
      await sync(); // 12/16 はまだ途中
      expect(c.read(streakProvider).restTickets, 1);
      clock.nextDay(); // 12/17：12/16 は 0 歩（実際に取得できた 0 歩）
      health.setSuccess(1500);
      await sync();
      final s = c.read(streakProvider);
      expect((s.currentStreak, s.restTickets), (8, 0));
      expect(
        count('kinomi'),
        8 + 2,
        reason: '歩いた 8 日分のおみやげ + ボーナス 2（券で歩数は増えない）',
      );
      await launch();
      final r = c.read(streakProvider);
      expect((r.currentStreak, r.restTickets, r.bestStreak), (8, 0, 8));
    });

    test('取得に失敗した日は途切れない（保留）', () async {
      await setUpWith();
      await walkDays(2, 1500); // 12/9・12/10
      clock.nextDay(); // 12/12（12/11 は開かず、取得にも失敗）
      health.failingDates.add('2026-12-11');
      health.setSuccess(1500);
      await sync();
      expect(c.read(streakProvider).currentStreak, 3);
    });

    test('旧版（v1.0.3）から直接移行：受け取り済みは二重にしない・連続とボーナスを引き継ぐ', () async {
      await setUpWith({
        'onboarding_completed': true,
        'pet_data': jsonEncode({
          'id': 'pet_001',
          'name': 'もちこ',
          'exp': 3,
          'stage': 0,
        }),
        'inventory_data': jsonEncode([
          {'foodId': 'kinomi', 'count': 1},
        ]),
        'reward_state_data': jsonEncode({
          'date': '2026-12-09',
          'claimedRewardIds': ['kinomi'],
        }),
        'streak_data': jsonEncode({
          'currentStreak': 3,
          'lastSuccessDate': '2026-12-08',
          'bonusClaimed3': true,
          'bonusClaimed7': false,
        }),
        'lifetime_steps_total': 20000,
        'daily_step_snapshot_date': '2026-12-09',
        'daily_step_snapshot_value': 1500,
      });
      health.setSuccess(3500);
      await sync();
      expect(count('kinomi'), 1, reason: '旧版で受け取った今日のきのみは二重にしない');
      expect(count('ninjin'), 1);
      expect(c.read(streakProvider).currentStreak, 4);
      expect(await grants('streak'), 1, reason: '旧版の 3 日ボーナス（受け取り済み）だけ');
      final s = await store().pendingSouvenirs();
      expect(s.items, {'ninjin': 1}, reason: '移行前の受け取りはおみやげに出さない');
    });

    test('Phase 1b の DB（版 1）から上げる：表示済みの位置・連続の引き継ぎ', () async {
      await setUpWith();
      health.setSuccess(1500);
      await sync();
      // 版 1 の状態に戻す（列は残るが、引き継ぎ前と同じ NULL にする）
      await db().rawDatabase.rawUpdate(
        'UPDATE streak SET anchor_date = NULL, anchor_streak = 0, anchor_run_start = NULL',
      );
      await db().rawDatabase.rawUpdate(
        'UPDATE meta SET souvenir_seen_rowid = NULL',
      );
      await launch();
      clock.nextDay();
      await sync();
      expect(c.read(streakProvider).currentStreak, 2);
      final s = await store().pendingSouvenirs();
      expect(s.items, {'kinomi': 1}, reason: '上げる前の付与は出さず、今日の分だけ');
    });

    test('データのリセット後もおみやげの表示が働く', () async {
      await setUpWith();
      health.setSuccess(1500);
      await sync();
      await store().resetGameData();
      clock.nextDay();
      health.setSuccess(1200);
      await sync();
      final s = await store().pendingSouvenirs();
      // リセットは付与記録も消す（Phase 1a と同じ）→ リセットした日の分も、きょうの分も届く
      expect(s.items, {'kinomi': 2});
      expect(c.read(inventoryProvider).fold(0, (n, i) => n + i.count), 2);
    });
  });

  group('旧データのモード（SharedPreferences）', () {
    test('今日の歩数で今日の分だけ自動で受け取る・まとめて表示', () async {
      final clock = FakeClock(DateTime(2026, 12, 9, 9))..install();
      addTearDown(clock.uninstall);
      final health = FakeHealthRepository(steps: 3200);
      final prefs = await preparePrefs({'onboarding_completed': true});
      final c = createContainer(prefs: prefs, health: health);
      c.listen(stepProvider, (_, _) {});
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      await c.read(gameActionsProvider).sync(SyncReason.manual);
      final store = c.read(gameStoreProvider);
      expect(store.usesDatabase, isFalse);
      final s = await store.pendingSouvenirs();
      expect(s.items, {'kinomi': 1, 'ninjin': 1});
      await store.markSouvenirsSeen(s.upTo);
      expect((await store.pendingSouvenirs()).isEmpty, isTrue);
    });
  });
}
