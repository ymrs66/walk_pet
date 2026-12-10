// Phase 1a 手順5：同期処理の直列化・日付変更への対応
//
// - 起動・復帰・手動の同期は GameActions.sync（StepSyncCoordinator）を通る
// - 同時に呼ばれても1回だけ実行される（R5）
// - 復帰の30秒ルールは、日付が変わった・前回失敗した場合には省略しない
// - 日付が変わったら報酬の受け取り状態を今日の分にする（K1）
// - 取得中に日付をまたいでも、前日分を取りこぼさず、二重にも数えない
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/models/health_permission_status.dart';
import 'package:walk_pet/domain/services/reward_service.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/domain/services/streak_service.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import '../db/db_test_support.dart';

void main() {
  late FakeClock clock;

  setUp(() => clock = FakeClock(DateTime(2026, 12, 9, 9))..install());
  tearDown(() => clock.uninstall());

  group('StepSyncCoordinator（単体）', () {
    test('実行中に呼ばれたら、新しく始めずに同じ結果を待つ', () async {
      var runs = 0;
      final co = StepSyncCoordinator(
        run: (r) async {
          runs++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return SyncOutcome(
            skipped: false,
            succeeded: true,
            date: ymd(clock.now),
          );
        },
      );
      final results = await Future.wait([
        co.sync(SyncReason.launch),
        co.sync(SyncReason.resume),
        co.sync(SyncReason.manual),
      ]);
      expect(runs, 1);
      expect(results.every((o) => identical(o, results.first)), isTrue);
      expect(co.isSyncing, isFalse);
    });

    test('復帰：30秒以内は省略、30秒を過ぎたら実行', () async {
      var runs = 0;
      final co = StepSyncCoordinator(
        run: (r) async {
          runs++;
          return SyncOutcome(
            skipped: false,
            succeeded: true,
            date: ymd(clock.now),
          );
        },
      );
      await co.sync(SyncReason.launch);
      clock.advance(const Duration(seconds: 29));
      expect((await co.sync(SyncReason.resume)).skipped, isTrue);
      clock.advance(const Duration(seconds: 2));
      expect((await co.sync(SyncReason.resume)).skipped, isFalse);
      expect(runs, 2);
    });

    test('復帰：30秒以内でも、日付が変わっていれば省略しない', () async {
      clock.setTo(DateTime(2026, 12, 9, 23, 59, 50));
      var runs = 0;
      final co = StepSyncCoordinator(
        run: (r) async {
          runs++;
          return SyncOutcome(
            skipped: false,
            succeeded: true,
            date: ymd(clock.now),
          );
        },
      );
      await co.sync(SyncReason.launch);
      clock.advance(const Duration(seconds: 15)); // 12/10 0:00:05
      expect((await co.sync(SyncReason.resume)).skipped, isFalse);
      expect(runs, 2);
    });

    test('復帰：30秒以内でも、前回が失敗なら省略しない', () async {
      var succeed = false;
      final co = StepSyncCoordinator(
        run: (r) async => SyncOutcome(
          skipped: false,
          succeeded: succeed,
          date: ymd(clock.now),
        ),
      );
      await co.sync(SyncReason.launch);
      succeed = true;
      expect((await co.sync(SyncReason.resume)).skipped, isFalse);
    });

    test('復帰：端末の時刻が戻っていたら省略しない', () async {
      final co = StepSyncCoordinator(
        run: (r) async =>
            SyncOutcome(skipped: false, succeeded: true, date: ymd(clock.now)),
      );
      await co.sync(SyncReason.launch);
      clock.setTo(clock.now.subtract(const Duration(seconds: 5)));
      expect((await co.sync(SyncReason.resume)).skipped, isFalse);
    });

    test('起動・手動は30秒以内でも省略しない', () async {
      var runs = 0;
      final co = StepSyncCoordinator(
        run: (r) async {
          runs++;
          return SyncOutcome(
            skipped: false,
            succeeded: true,
            date: ymd(clock.now),
          );
        },
      );
      await co.sync(SyncReason.launch);
      await co.sync(SyncReason.manual);
      await co.sync(SyncReason.launch);
      expect(runs, 3);
    });

    test('同期が例外で終わっても、次の同期は実行できる（復帰でも省略しない）', () async {
      var fail = true;
      var runs = 0;
      final co = StepSyncCoordinator(
        run: (r) async {
          runs++;
          if (fail) throw StateError('取得中に例外');
          return SyncOutcome(
            skipped: false,
            succeeded: true,
            date: ymd(clock.now),
          );
        },
      );
      await expectLater(co.sync(SyncReason.launch), throwsStateError);
      expect(co.isSyncing, isFalse);
      fail = false;
      final o = await co.sync(SyncReason.resume);
      expect(o.skipped, isFalse);
      expect(o.succeeded, isTrue);
      expect(runs, 2);
    });
  });

  // Phase 1b：同じテストを、旧データ（移行前の一時的なモード）と SQLite（ふだん）の両方で行う
  for (final useDb in [false, true]) {
    group('GameActions.sync（アプリ全体・${useDb ? 'SQLite' : '旧データ'}）', () {
      late FakeHealthRepository health;
      late ProviderContainer c;

      Future<void> launch([Map<String, Object> values = const {}]) async {
        final prefs = await preparePrefs(values);
        c = useDb
            ? await createDbContainer(
                prefs: prefs,
                health: health,
                locations: await tempLocations(),
              )
            : createContainer(prefs: prefs, health: health);
        c.listen(stepProvider, (_, _) {});
      }

      /// 今日より前の日の合計（旧データの lifetime_steps_total と同じ意味）
      Future<int> lifetime() async {
        if (!useDb) {
          return c
                  .read(sharedPreferencesProvider)
                  .getInt('lifetime_steps_total') ??
              0;
        }
        final db = (c.read(gameStoreProvider) as DbGameStore).db;
        return pastDaysTotal(db, ymd(clock.now));
      }

      int count(String id) => c
          .read(inventoryProvider)
          .where((i) => i.foodId == id)
          .fold(0, (s, i) => s + i.count);

      setUp(() async {
        health = FakeHealthRepository(
          steps: 0,
          permissionStatus: HealthPermissionStatus.granted,
        );
        await launch();
      });

      test('R5：起動・復帰・手動が同時に起きても、取得1回・前日分の加算1回', () async {
        health.setSuccess(3000);
        await c.read(gameActionsProvider).sync(SyncReason.launch);
        clock.nextDay();
        health
          ..setSuccess(100)
          ..delay = const Duration(milliseconds: 10);
        final before = health.getTodayStepsCalls;
        await Future.wait([
          c.read(gameActionsProvider).sync(SyncReason.launch),
          c.read(gameActionsProvider).sync(SyncReason.resume),
          c.read(gameActionsProvider).sync(SyncReason.manual),
        ]);
        expect(health.getTodayStepsCalls - before, 1);
        expect(health.maxConcurrent, 1);
        expect(await lifetime(), 3000);
        expect(c.read(totalStepsProvider), 3100);
      });

      test('同時に呼ばれても、連続ボーナスは1回だけ', () async {
        for (var d = 1; d <= 2; d++) {
          health.setSuccess(1500);
          await c.read(gameActionsProvider).sync(SyncReason.launch);
          clock.nextDay();
        }
        health
          ..setSuccess(1500)
          ..delay = const Duration(milliseconds: 10);
        final results = await Future.wait([
          c.read(gameActionsProvider).sync(SyncReason.launch),
          c.read(gameActionsProvider).sync(SyncReason.manual),
        ]);
        expect(results.first.bonuses, [StreakBonus.day3]);
        // Phase 1c：3 日分のおみやげ（きのみ）も自動で届く → 3 + ボーナス 1
        expect(count('kinomi'), 4);
      });

      test('K1：開いたまま日付が変わり、復帰すると今日の報酬が届く', () async {
        health.setSuccess(1500);
        await c.read(gameActionsProvider).sync(SyncReason.launch);
        // Phase 1c：受け取りボタンではなく同期で自動で届く
        expect(count('kinomi'), 1);

        clock.advance(const Duration(hours: 15)); // 翌日 0:00
        health.setSuccess(1200);
        await c.read(gameActionsProvider).sync(SyncReason.resume);
        final status = c
            .read(rewardStatusListProvider)
            .firstWhere((r) => r.food.id == 'kinomi')
            .status;
        expect(status, RewardStatusType.claimed);
        expect(await c.read(gameActionsProvider).claimReward('kinomi'), isFalse);
        expect(count('kinomi'), 2);
      });

      test('K1：同期の前に受け取りを押しても、前日の歩数で今日の報酬を判定しない', () async {
        health.setSuccess(5000);
        await c.read(gameActionsProvider).sync(SyncReason.launch);
        clock.nextDay();
        health.setSuccess(200); // 今日はまだ 200 歩
        expect(
          await c.read(gameActionsProvider).claimReward('osakana'),
          isFalse,
        );
        // きのうの 5,000 歩の分（自動で届いた 1 個）だけ。今日の 200 歩では増えない
        expect(count('osakana'), 1);
        expect(c.read(totalStepsProvider), 5200, reason: '受け取りの前に同期された');
      });

      test('取得中に日付をまたいだ：前日の最後の歩数を前日分として残し、今日の歩数を取り直す', () async {
        clock.setTo(DateTime(2026, 12, 9, 23, 0));
        health.setSuccess(2000);
        await c.read(gameActionsProvider).sync(SyncReason.launch);

        clock.setTo(DateTime(2026, 12, 9, 23, 59, 59));
        health
          ..delay = const Duration(milliseconds: 20)
          ..enqueue(FakeStepOutcome.success, steps: 3000) // 前日の最後の値
          ..enqueue(FakeStepOutcome.success, steps: 10); // 今日の値
        final pending = c.read(gameActionsProvider).sync(SyncReason.manual);
        await Future<void>.delayed(const Duration(milliseconds: 5));
        clock.advance(const Duration(seconds: 10)); // 取得中に 12/10 になる
        await pending;

        expect(await lifetime(), 3000, reason: '前日の最後の値（2000ではなく3000）が1回だけ入る');
        expect(c.read(totalStepsProvider), 3010);
        if (useDb) {
          final db = (c.read(gameStoreProvider) as DbGameStore).db;
          expect(await stepDay(db, '2026-12-10'), containsPair('steps', 10));
        } else {
          final prefs = c.read(sharedPreferencesProvider);
          expect(prefs.getString('daily_step_snapshot_date'), '2026-12-10');
          expect(prefs.getInt('daily_step_snapshot_value'), 10);
        }
        // 前日の歩数で今日の連続記録を付けていない（今日は 10 歩）
        expect(c.read(streakProvider).lastSuccessDate, '2026-12-09');
      });

      test('端末の時刻を戻しても、累計は二重に加算されない', () async {
        health.setSuccess(3000);
        await c.read(gameActionsProvider).sync(SyncReason.launch);
        clock.nextDay();
        health.setSuccess(500);
        await c.read(gameActionsProvider).sync(SyncReason.manual);
        expect(await lifetime(), 3000);

        clock.setTo(DateTime(2026, 12, 9, 20)); // 前日に戻す
        health.setSuccess(3200);
        await c.read(gameActionsProvider).sync(SyncReason.manual);
        clock.setTo(DateTime(2026, 12, 10, 21)); // 元に戻す
        health.setSuccess(800);
        await c.read(gameActionsProvider).sync(SyncReason.manual);
        if (useDb) {
          // 台帳は日付ごとにヘルスケアの値を記録し、増えた分だけ足す。
          // 前日（12/9）のヘルスケアの値が 3200 になった分（200）は入るが、二重には数えない。
          expect(await lifetime(), 3200);
          expect(c.read(totalStepsProvider), 4000);
        } else {
          // 旧データは保存済みより前の日付の歩数を無視する
          expect(await lifetime(), 3000);
          expect(c.read(totalStepsProvider), 3800);
        }
      });

      test('取得に失敗した後、30秒以内の復帰でも再取得する（失敗からの復旧）', () async {
        health.setFailure();
        final r1 = await c.read(gameActionsProvider).sync(SyncReason.launch);
        expect(r1.skipped, isFalse);
        clock.advance(const Duration(seconds: 5));
        health.setSuccess(2500);
        final calls = health.getTodayStepsCalls;
        final r2 = await c.read(gameActionsProvider).sync(SyncReason.resume);
        expect(r2.skipped, isFalse);
        expect(health.getTodayStepsCalls, calls + 1);
        expect(c.read(totalStepsProvider), 2500);
      });

      test('成功した直後（30秒以内）の復帰は省略され、ヘルスケアに問い合わせない', () async {
        health.setSuccess(2500);
        await c.read(gameActionsProvider).sync(SyncReason.launch);
        clock.advance(const Duration(seconds: 10));
        final calls = health.getTodayStepsCalls;
        final r = await c.read(gameActionsProvider).sync(SyncReason.resume);
        expect(r.skipped, isTrue);
        expect(health.getTodayStepsCalls, calls);
      });

      test('権限がないときは歩数を取得しない。手動（許可の直後）は権限を確認し直さない', () async {
        health.permissionStatus = HealthPermissionStatus.denied;
        // （テストで stepProvider を購読した時点の1回は除く）
        final fetches = health.getTodayStepsCalls;
        await c.read(gameActionsProvider).sync(SyncReason.launch);
        expect(health.getTodayStepsCalls, fetches);

        health.requestResult = HealthPermissionStatus.granted;
        await c.read(healthPermissionProvider.notifier).request();
        final checks = health.checkPermissionCalls;
        health.setSuccess(1000);
        await c.read(gameActionsProvider).sync(SyncReason.manual);
        expect(health.checkPermissionCalls, checks);
        expect(c.read(totalStepsProvider), 1000);
      });

      test('変身の期限切れは同期の結果で知らせる', () async {
        await launch({
          'pet_data':
              '{"id":"pet_001","name":"ぴよすけ","exp":1,"stage":0,"form":1,"formUntilDate":"2026-12-09T08:00:00.000"}',
        });
        final r = await c.read(gameActionsProvider).sync(SyncReason.launch);
        expect(r.formExpired, isTrue);
        expect(c.read(petProvider).isTransformed, isFalse);
      });
    });
  }
}
