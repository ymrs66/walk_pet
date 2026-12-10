import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/db/db_schema.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/game_db_reader.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/repositories/game_repository.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/step_ledger.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import 'db_test_support.dart';

/// Phase 1b 1b-5：日別の歩数台帳（報告書57 §5、64 §4.2）
void main() {
  const h = DbSchema.healthAlias;
  late FakeClock clock;
  late StorageLocations loc;
  late FakeHealthRepository health;
  late SharedPreferences prefs;
  late ProviderContainer c;

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 1, 9))..install();
    addTearDown(clock.uninstall);
    loc = await tempLocations();
    health = FakeHealthRepository(steps: 0);
    prefs = await preparePrefs();
    c = await createDbContainer(prefs: prefs, health: health, locations: loc);
    c.listen(stepProvider, (_, _) {});
  });

  DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
  GameDatabase db() => store().db;
  Future<HomeSyncResult> sync([SyncReason r = SyncReason.launch]) =>
      c.read(gameActionsProvider).sync(r);
  String day(int d) => '2026-12-${d.toString().padLeft(2, '0')}';
  Future<Map<String, Object?>?> row(String date) => stepDay(db(), date);
  int total() => c.read(totalStepsProvider);
  Future<int> energy() => GameDbReader.readEnergyTotal(db().reader);

  group('取得と補完', () {
    test('開かなかった日：今日を先に取り、その後で開かなかった日を取り直す', () async {
      health.setSuccess(1000);
      await sync();
      // 12/2〜12/4 は開かなかった（ヘルスケアには記録がある）
      health.history.addAll({day(2): 2000, day(3): 0, day(4): 4000});
      clock.setTo(DateTime(2026, 12, 5, 9));
      health.setSuccess(500);
      health.rangeCalls.clear();
      final before = health.getTodayStepsCalls;
      await sync();
      expect(health.getTodayStepsCalls, before + 1, reason: '今日は 1 回');
      expect(health.rangeCalls.take(3), [
        day(4),
        day(3),
        day(2),
      ], reason: '取得していない日を新しい順に');
      expect((await row(day(3)))!['steps'], 0, reason: '本当に 0 歩の日は 0 として記録');
      expect((await row(day(3)))!['status'], isNot('failed'));
      expect(total(), 1000 + 2000 + 0 + 4000 + 500);
    });

    test(
      '31 日を超えて開かなかった：1 回の同期は 31 日（今日＋30 日）まで。残りは次の同期で続きから（飛ばさない）',
      () async {
        health.setSuccess(100);
        await sync();
        for (var i = 1; i <= 45; i++) {
          final d = DateTime(2026, 12, 1 + i);
          health.history[GameDatabase.dateString(d)] = 10;
        }
        clock.setTo(DateTime(2027, 1, 16, 9)); // 46 日後
        health.setSuccess(7);
        health.rangeCalls.clear();
        await sync();
        expect(health.rangeCalls.length, StepLedger.maxDaysPerSync - 1);
        expect(health.rangeCalls.first, '2027-01-15');
        final firstTotal = total();
        health.rangeCalls.clear();
        await sync(SyncReason.manual);
        // 残りの古い日（12/2〜12/16）を取得。その後、まだ確定していない日を取り直す
        expect(health.rangeCalls.take(15).toSet(), {
          for (var d = 2; d <= 16; d++) day(d),
        });
        expect(total(), greaterThan(firstTotal));
        expect(total(), 100 + 45 * 10 + 7);
        // 台帳を始めた日から今日まで、取得していない日は残っていない
        final rows = await db().reader.query('$h.step_days');
        expect(rows.length, 47);
      },
    );

    test('取得に失敗した日は「失敗」として残し（0 歩にしない）、次の同期で取り直す', () async {
      health.setSuccess(100);
      await sync();
      health.history[day(2)] = 2500;
      health.failingDates.add(day(2));
      clock.setTo(DateTime(2026, 12, 3, 9));
      health.setSuccess(300);
      await sync();
      final failed = await row(day(2));
      expect(failed!['steps'], isNull);
      expect(failed['status'], 'failed');
      expect(total(), 400);
      health.failingDates.clear();
      await sync(SyncReason.manual);
      expect((await row(day(2)))!['steps'], 2500);
      expect(total(), 2900);
    });

    test('取得に失敗しても、前に取れた値を残す（表示も記録も 0 にしない）', () async {
      health.setSuccess(3000);
      await sync();
      health.setFailure();
      await sync(SyncReason.manual);
      expect((await row(day(1)))!['steps'], 3000);
      expect(total(), 3000);
    });

    test('取得に失敗し続ける古い日は、10 回・7 日より古ければあきらめる（他の日の取得を妨げない）', () async {
      health.setSuccess(100);
      await sync();
      health.failingDates.add(day(2));
      for (var d = 3; d <= 12; d++) {
        clock.setTo(DateTime(2026, 12, d, 9));
        await sync(SyncReason.manual);
      }
      final r = await row(day(2));
      expect(r!['steps'], isNull);
      expect(r['status'], 'frozen');
      health.rangeCalls.clear();
      clock.setTo(DateTime(2026, 12, 13, 9));
      await sync(SyncReason.manual);
      expect(health.rangeCalls, isNot(contains(day(2))));
    });
  });

  group('遅れて届いた歩数・確定', () {
    test('前日の歩数が後から増えた（腕時計の同期が遅れた）→ 増えた分だけ足す。減っても減らさない', () async {
      health.setSuccess(2000);
      await sync();
      clock.setTo(DateTime(2026, 12, 2, 9));
      health.history[day(1)] = 2600;
      health.setSuccess(100);
      await sync();
      var r = await row(day(1));
      expect(r!['counted_steps'], 2600);
      expect(total(), 2700);
      // ヘルスケアの修正で減った
      health.history[day(1)] = 2400;
      clock.advance(StepLedger.refetchInterval);
      await sync(SyncReason.manual);
      r = await row(day(1));
      expect(r!['steps'], 2400, reason: '実際の値は記録する');
      expect(r['max_steps'], 2600);
      expect(r['counted_steps'], 2600, reason: '累計は減らさない');
      expect(total(), 2700);
    });

    test('直近 7 日間は取り直す。その日が終わって 7 日たってから取得できたら確定し、それ以後は取り直さない', () async {
      health.setSuccess(2000);
      await sync();
      for (var d = 2; d <= 8; d++) {
        clock.setTo(DateTime(2026, 12, d, 9));
        health.history[day(1)] = 2000 + d * 100; // 遅れて届き続ける
        health.setSuccess(10);
        await sync();
        expect(
          (await row(day(1)))!['status'],
          'open',
          reason: '12/$d：まだ 7 日たっていない',
        );
      }
      expect((await row(day(1)))!['counted_steps'], 2800);
      clock.setTo(DateTime(2026, 12, 9, 9));
      health.history[day(1)] = 2900;
      await sync(SyncReason.manual);
      expect((await row(day(1)))!['status'], 'frozen');
      expect((await row(day(1)))!['counted_steps'], 2900);
      health.history[day(1)] = 9999;
      health.rangeCalls.clear();
      clock.advance(const Duration(days: 1));
      await sync(SyncReason.manual);
      expect(health.rangeCalls, isNot(contains(day(1))));
      expect((await row(day(1)))!['counted_steps'], 2900);
    });

    test('取得できている直近の日は、前回の取得から 6 時間たつまで取り直さない（失敗した日は毎回取り直す）', () async {
      health.setSuccess(2000);
      await sync();
      clock.setTo(DateTime(2026, 12, 2, 9));
      health.failingDates.add(day(1));
      health.setSuccess(10);
      await sync(); // 12/1 の取り直しに失敗（前の値 2000 は残る）
      clock.setTo(DateTime(2026, 12, 3, 9));
      health.failingDates.clear();
      health.history.addAll({day(1): 2100, day(2): 500});
      await sync();
      expect((await row(day(2)))!['counted_steps'], 500);
      health.rangeCalls.clear();
      clock.advance(const Duration(hours: 1));
      await sync(SyncReason.manual);
      expect(health.rangeCalls, isEmpty, reason: '1 時間後：取り直さない');
      clock.advance(StepLedger.refetchInterval);
      await sync(SyncReason.manual);
      expect(health.rangeCalls.toSet(), {day(1), day(2)});
    });
  });

  group('区間・タイムゾーン・夏時間', () {
    test('夏時間で 23 時間・25 時間の日も、その日の 0 時〜翌日 0 時。隣の日と重ならない', () {
      // 3/8 の 2:00 に 1 時間進む地域を再現（UTC-8 → UTC-7）
      DateTime midnight(int y, int m, int d) {
        final offset = DateTime(y, m, d).isBefore(DateTime(2026, 3, 9)) ? 8 : 7;
        return DateTime.utc(y, m, d, offset);
      }

      final w8 = StepLedger.naturalWindow(
        '2026-03-08',
        localMidnight: midnight,
      );
      final w9 = StepLedger.naturalWindow(
        '2026-03-09',
        localMidnight: midnight,
      );
      expect(w8.end.difference(w8.start), const Duration(hours: 23));
      expect(w9.start, w8.end, reason: '重ならず・すき間なく');
      expect(w9.end.difference(w9.start), const Duration(hours: 24));
    });

    test('タイムゾーンが変わり、今日の 0 時が前日の区間と重なる → 重ならない区間で取り直す（二重に数えない）', () async {
      health.setSuccess(2000);
      await sync();
      // 前日（12/1）の区間を、今日（12/2）の 0 時より 3 時間後まで記録した状態にする
      // （西へ移動して、前日の区間の終わりが今日の 0 時より後になった）
      final natural2 = StepLedger.naturalWindow(day(2));
      await db().write(
        't',
        (w) => w.txn.update(
          '$h.step_windows',
          {
            'end_utc': natural2.start
                .add(const Duration(hours: 3))
                .toUtc()
                .toIso8601String(),
          },
          where: 'local_date = ?',
          whereArgs: [day(1)],
        ),
      );
      clock.setTo(DateTime(2026, 12, 2, 9));
      health.setSuccess(800); // 0 時からの値（前日と重なる 3 時間を含む）
      final calls = <String>[];
      health.rangeCalls.clear();
      c.invalidate(stepProvider);
      final todaySteps = await c.read(stepProvider.future);
      expect(todaySteps.steps, 800);
      health.history[day(2)] = 650; // 重ならない区間（3 時から）の値
      await store().recordSteps(todaySteps, health);
      calls.addAll(health.rangeCalls);
      expect(calls, [day(2)], reason: '重ならない区間で取り直した');
      final w = await db().reader.query(
        '$h.step_windows',
        where: 'local_date = ?',
        whereArgs: [day(2)],
      );
      expect(
        DateTime.parse(w.single['start_utc'] as String),
        natural2.start.add(const Duration(hours: 3)).toUtc(),
      );
      expect((await row(day(2)))!['counted_steps'], 650);
    });

    test('取得した区間は最初の取得で決まり、その後は同じ区間で取り直す', () async {
      health.setSuccess(2000);
      await sync();
      final first = await db().reader.query('$h.step_windows');
      clock.setTo(DateTime(2026, 12, 2, 9));
      health.setSuccess(10);
      await sync();
      final again = await db().reader.query(
        '$h.step_windows',
        where: 'local_date = ?',
        whereArgs: [day(1)],
      );
      expect(again.single, first.single);
    });
  });

  group('実際の歩数・旧データの累計・育成用エネルギーを分ける', () {
    test('エネルギーの記録は増えた分だけ。育成（EXP）は歩数で変わらない', () async {
      health.setSuccess(1000);
      await sync();
      health.setSuccess(1500);
      await sync(SyncReason.manual);
      health.setSuccess(1500);
      await sync(SyncReason.manual);
      expect(await energy(), 1500);
      final r = await row(day(1));
      expect(r!['energy_applied'], 1500);
      expect(r['counted_steps'], 1500);
      expect(c.read(petProvider).exp, 0);
      final grants = await db().reader.query('$h.energy_grants');
      expect(grants.map((g) => g['amount']), [1000, 500]);
      expect(grants.every((g) => g['source'] == 'measured'), isTrue);
    });
  });

  group('移行の直後の同期：旧版と同じ表示になる（本物の台帳で確認）', () {
    // (説明, 旧データのスナップショットの日付, 値, 移行の後に取得する今日の歩数, 次の日の歩数)
    final cases = <(String, String, int, int, int)>[
      ('移行当日のスナップショット・増えた', '2026-12-10', 3000, 5000, 800),
      ('移行当日のスナップショット・変わらない', '2026-12-10', 3000, 3000, 0),
      ('前日のスナップショット', '2026-12-09', 3000, 1200, 400),
      ('数日前のスナップショット', '2026-12-05', 3000, 800, 900),
      ('スナップショットなし（旧累計だけ）', '', 0, 2000, 100),
    ];
    for (final (name, snapDate, snapValue, todaySteps, nextDaySteps) in cases) {
      test(name, () async {
        clock.setTo(DateTime(2026, 12, 10, 10));
        final values = <String, Object>{
          'pet_data': jsonEncode({
            'id': 'pet_001',
            'name': 'もち',
            'exp': 3,
            'stage': 0,
            'form': 0,
          }),
          'lifetime_steps_total': 50000,
          if (snapDate.isNotEmpty) 'daily_step_snapshot_date': snapDate,
          if (snapDate.isNotEmpty) 'daily_step_snapshot_value': snapValue,
        };
        // 旧版（Phase 1a のコード）
        final oldPrefs = await preparePrefs(values);
        final repo = GameRepository(LocalDatasource(oldPrefs));
        await repo.updateStepSnapshot(todaySteps);
        final oldToday = repo.loadTotalSteps(repo.todaySnapshotSteps());
        clock.nextDay();
        await repo.updateStepSnapshot(nextDaySteps);
        final oldNext = repo.loadTotalSteps(repo.todaySnapshotSteps());

        // 新しい保存（同じ旧データから移行 → 本物の台帳で同期）
        clock.setTo(DateTime(2026, 12, 10, 10));
        await closeDbContainer(c);
        final newPrefs = await preparePrefs(values);
        final newLoc = await tempLocations();
        health = FakeHealthRepository(steps: todaySteps);
        if (snapDate == '2026-12-10') health.history[snapDate] = snapValue;
        c = await createDbContainer(
          prefs: newPrefs,
          health: health,
          locations: newLoc,
        );
        c.listen(stepProvider, (_, _) {});
        await sync();
        expect(total(), oldToday, reason: '移行した日');
        await sync(SyncReason.manual);
        expect(total(), oldToday, reason: '同じ値でもう一度同期しても増えない');
        clock.nextDay();
        health.setSuccess(nextDaySteps);
        await sync(SyncReason.manual);
        expect(total(), oldNext, reason: '次の日');
      });
    }
  });
}
