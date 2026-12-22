// 既知の不具合（報告書26 §1 の R1〜R9 ほか）— SQLite で動くとき（Phase 1b）。
//
// 以前 known_issues_test.dart で skip にしていた「Phase 1b で完全対応」の R1〜R4 を、ここで skip なしで確かめる。
// 強制終了は、保存処理の途中の地点（GameDatabase.debugCrashAt）で例外を投げて再現する。
// 例外はトランザクションの中で起きるので、その書き込みは丸ごと取り消される
// （実際の強制終了で journal から元に戻るのと同じ。報告書61・62 で確認）。
// その後、DB を閉じて開き直す（＝再起動）。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/services/reward_service.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  late FakeClock clock;
  late FakeHealthRepository health;
  late SharedPreferences prefs;
  late StorageLocations loc;
  late ProviderContainer c;

  /// アプリを起動する（前の DB を閉じて、同じファイルを開き直す = 再起動）
  Future<void> launch() async {
    try {
      await closeDbContainer(c);
    } catch (_) {}
    c = await createDbContainer(prefs: prefs, health: health, locations: loc);
    c.listen(stepProvider, (_, _) {});
  }

  GameActions actions() => c.read(gameActionsProvider);
  GameDatabase db() => (c.read(gameStoreProvider) as DbGameStore).db;

  Future<HomeSyncResult> sync([SyncReason r = SyncReason.launch]) =>
      actions().sync(r);

  /// [point] で強制終了させて [f] を実行する
  Future<void> crashAt(String point, Future<Object?> Function() f) async {
    GameDatabase.debugCrashAt = point;
    try {
      await f();
      fail('$point で止まらなかった');
    } on SimulatedCrash {
      // 強制終了したものとみなす
    } finally {
      GameDatabase.debugCrashAt = null;
    }
  }

  int count(String foodId) => c
      .read(inventoryProvider)
      .where((i) => i.foodId == foodId)
      .fold(0, (s, i) => s + i.count);

  Future<int> lifetime() => pastDaysTotal(db(), ymd(clock.now));

  Future<void> twoDaysWalked() async {
    for (var day = 1; day <= 2; day++) {
      health.setSuccess(1500);
      await sync();
      clock.nextDay();
    }
    health.setSuccess(1500);
  }

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 9, 9))..install();
    addTearDown(clock.uninstall);
    health = FakeHealthRepository(steps: 0);
    prefs = await preparePrefs();
    loc = await tempLocations();
    c = await createDbContainer(prefs: prefs, health: health, locations: loc);
    c.listen(stepProvider, (_, _) {});
  });

  group('R1〜R4：どこで強制終了しても「全部」か「何もなし」（以前の skip を解消）', () {
    // Phase 1c：おみやげは同期の中で自動で付与する（強制終了の地点も同期の中に変わった）
    for (final point in ['settleWalks:rewards', 'settleWalks:beforeCommit']) {
      test(
        'R1 おみやげ（$point）：付与の記録と食材は両方か、どちらもなし → 再起動後に 1 回だけ届く',
        () async {
          health.setSuccess(1200);
          await crashAt(point, () => sync());
          await launch();
          expect(count('kinomi'), 0);
          expect(c.read(rewardStateProvider).hasClaimed('kinomi'), isFalse);
          await sync();
          expect(count('kinomi'), 1);
          expect(c.read(rewardStateProvider).hasClaimed('kinomi'), isTrue);
          await sync(SyncReason.manual);
          expect(await actions().claimReward('kinomi'), isFalse);
          expect(count('kinomi'), 1);
        },
      );
    }

    for (final point in ['feed:pet', 'feed:beforeCommit']) {
      test('R2 ごはん（$point）：EXP・最後に食べた時刻と食材は両方か、どちらもなし', () async {
        // たまごは食べないので、生まれた子で（Ver.2.1）
        await c.read(gameStoreProvider).debugSetGrowth(GrowthStage.baby, null);
        await c.read(gameStoreProvider).debugAddFood('kinomi');
        await crashAt(point, () => actions().feedPet('kinomi'));
        await launch();
        expect(c.read(petProvider).exp, 0);
        expect(count('kinomi'), 1);
        expect(c.read(gameStateProvider).lastFedAt, isNull);
        expect(await actions().feedPet('kinomi'), isTrue);
        expect(c.read(petProvider).exp, 1);
        expect(count('kinomi'), 0);
        expect(c.read(gameStateProvider).lastFedAt, clock.now);
      });
    }

    // Phase 1c：連続記録とボーナスは、おみやげと同じトランザクション（settleWalks）
    for (final point in [
      'settleWalks:rewards',
      'settleWalks:streak',
      'settleWalks:beforeCommit',
    ]) {
      test('R3 連続ボーナス（$point）：1 回だけ・必ず付与される', () async {
        await twoDaysWalked();
        // 1・2 日目のおみやげ（きのみ）は自動で届いている
        expect(count('kinomi'), 2);
        await crashAt(point, () => sync());
        await launch();
        expect(c.read(streakProvider).currentStreak, 2, reason: '連続記録も元に戻る');
        expect(count('kinomi'), 2, reason: '3 日目のおみやげもボーナスも入っていない');
        final r = await sync();
        expect(r.bonuses.length, 1);
        expect(c.read(streakProvider).currentStreak, 3);
        expect(count('kinomi'), 4, reason: '3 日分のおみやげ + ボーナス 1');
        await sync(SyncReason.manual);
        expect(count('kinomi'), 4);
      });
    }

    for (final point in ['recordSteps:stepDay', 'recordSteps:beforeCommit']) {
      test('R4 累計歩数（$point）：前日分は 1 回だけ・必ず累計に入る', () async {
        health.setSuccess(3000);
        await sync();
        clock.nextDay();
        health.setSuccess(100);
        await crashAt(point, () => sync());
        await launch();
        await sync();
        expect(await lifetime(), 3000);
        expect(c.read(totalStepsProvider), 3100);
      });
    }

    test('R4：今日は記録済み・付与の前に強制終了しても、二重にならず 1 回だけ届く', () async {
      health.setSuccess(3000);
      await sync();
      clock.nextDay();
      health.history['2026-12-09'] = 3400; // 前日の歩数が遅れて増えた（反映しない。Phase 6-5）
      health.setSuccess(1200);
      await crashAt('settleWalks:energy', () => sync());
      await launch();
      await sync();
      await sync(SyncReason.manual);
      expect(await lifetime(), 3000);
      expect(c.read(totalStepsProvider), 4200);
    });
  });

  group('対応済みの不具合（SQLite でも同じく正しい）', () {
    test('R5 並行実行：起動直後の同期と復帰時の同期が重なっても、前日分は1回だけ', () async {
      health.setSuccess(3000);
      await sync();
      clock.nextDay();
      health
        ..setSuccess(100)
        ..delay = const Duration(milliseconds: 10);
      await Future.wait([sync(SyncReason.launch), sync(SyncReason.resume)]);
      expect(await lifetime(), 3000);
    });

    test('R5（参考）：入口を通さずに歩数の更新が重なっても、前日分は1回だけ', () async {
      health.setSuccess(3000);
      await actions().refreshSteps();
      clock.nextDay();
      health
        ..setSuccess(100)
        ..delay = const Duration(milliseconds: 10);
      await Future.wait([actions().refreshSteps(), actions().refreshSteps()]);
      expect(await lifetime(), 3000);
    });

    test('R9 取得失敗：その日の最後の同期が失敗でも、取得できていた値が残る', () async {
      health.setSuccess(3000);
      await sync();
      health.setFailure();
      await sync();
      expect(c.read(totalStepsProvider), 3000, reason: '失敗しても前回の値');
      final day = await stepDay(db(), '2026-12-09');
      expect(day!['steps'], 3000, reason: '失敗で 0 にしない');
      clock.nextDay();
      health.setSuccess(100);
      await sync();
      expect(await lifetime(), 3000);
    });

    test('K1 日付またぎ：開いたまま日付が変わっても、復帰すると今日の報酬が届く', () async {
      health.setSuccess(1500);
      await sync();
      expect(count('kinomi'), 1);
      clock.nextDay();
      health.setSuccess(1500);
      await sync(SyncReason.resume);
      final status = c
          .read(rewardStatusListProvider)
          .firstWhere((r) => r.food.id == 'kinomi')
          .status;
      // Phase 1c：受け取りボタンではなく自動で届く
      expect(status, RewardStatusType.claimed);
      expect(count('kinomi'), 2);
    });
  });
}
