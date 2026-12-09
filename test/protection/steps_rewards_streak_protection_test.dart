// Phase 1a 手順3：現行動作の保護（歩数報酬・連続記録・累計歩数・権限状態）
//
// 本番と同じ Provider 構成（GameActions など）を使い、
// 保存先（SharedPreferences のモック）とヘルスケア（FakeHealthRepository）
// だけを差し替えて確認する。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/models/health_permission_status.dart';
import 'package:walk_pet/domain/services/reward_service.dart';
import 'package:walk_pet/domain/services/streak_service.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  late FakeClock clock;
  late FakeHealthRepository health;
  late ProviderContainer c;

  Future<void> setUpContainer([Map<String, Object> prefsValues = const {}]) async {
    final prefs = await preparePrefs(prefsValues);
    c = createContainer(prefs: prefs, health: health);
    // stepProvider は autoDispose のため、テスト中は購読して保持する
    c.listen(stepProvider, (_, _) {});
  }

  /// ホーム画面の起動時・復帰時と同じ順序（歩数 → 連続記録）
  Future<List<StreakBonus>> syncLikeHome() async {
    await c.read(gameActionsProvider).refreshSteps();
    return c.read(gameActionsProvider).checkAndUpdateStreak();
  }

  int countOf(String foodId) => c
      .read(inventoryProvider)
      .where((i) => i.foodId == foodId)
      .fold(0, (sum, i) => sum + i.count);

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 9, 9, 0))..install();
    health = FakeHealthRepository(steps: 0);
    await setUpContainer();
  });
  tearDown(() => clock.uninstall());

  group('歩数報酬', () {
    test('歩数に応じて 未到達 → 受取可能 になる（境界値）', () async {
      health.setSuccess(2999);
      await syncLikeHome();
      final s = {
        for (final r in c.read(rewardStatusListProvider)) r.food.id: r.status
      };
      expect(s['kinomi'], RewardStatusType.available);
      expect(s['ninjin'], RewardStatusType.locked);

      health.setSuccess(3000);
      await syncLikeHome();
      final s2 = {
        for (final r in c.read(rewardStatusListProvider)) r.food.id: r.status
      };
      expect(s2['ninjin'], RewardStatusType.available);
      expect(s2['osakana'], RewardStatusType.locked);
    });

    test('受け取ると在庫に入り、同じ日は二度受け取れない', () async {
      health.setSuccess(5200);
      await syncLikeHome();
      expect(await c.read(gameActionsProvider).claimReward('osakana'), isTrue);
      expect(countOf('osakana'), 1);
      expect(await c.read(gameActionsProvider).claimReward('osakana'), isFalse);
      expect(countOf('osakana'), 1);
      final status = c
          .read(rewardStatusListProvider)
          .firstWhere((r) => r.food.id == 'osakana')
          .status;
      expect(status, RewardStatusType.claimed);
    });

    test('歩数が足りなければ受け取れない', () async {
      health.setSuccess(999);
      await syncLikeHome();
      expect(await c.read(gameActionsProvider).claimReward('kinomi'), isFalse);
      expect(countOf('kinomi'), 0);
    });

    test('歩数の取得に失敗している間は、報酬の一覧を出さない', () async {
      health.setFailure();
      await syncLikeHome();
      expect(c.read(rewardStatusListProvider), isEmpty);
    });

    test('翌日（アプリを起動し直した場合）は、また受け取れる', () async {
      health.setSuccess(1500);
      await syncLikeHome();
      await c.read(gameActionsProvider).claimReward('kinomi');

      // 翌日に起動し直す（保存データは引き継ぐ）
      final saved = Map<String, Object>.from(
          {for (final k in c.read(sharedPreferencesProvider).getKeys())
            k: c.read(sharedPreferencesProvider).get(k)!});
      clock.nextDay();
      await setUpContainer(saved);
      health.setSuccess(1200);
      await syncLikeHome();
      expect(await c.read(gameActionsProvider).claimReward('kinomi'), isTrue);
      expect(countOf('kinomi'), 2);
    });
  });

  group('ごはん（GameActions.feedPet）', () {
    test('成功すると EXP が増え、きもちが「うれしい」になり、食事時刻が保存される', () async {
      health.setSuccess(1000);
      await syncLikeHome();
      await c.read(gameActionsProvider).claimReward('kinomi');
      expect(await c.read(gameActionsProvider).feedPet('kinomi'), isTrue);
      expect(c.read(petProvider).exp, 1);
      expect(c.read(emotionProvider).name, 'happy');
      final lastFed =
          c.read(sharedPreferencesProvider).getString('last_fed_at');
      expect(DateTime.parse(lastFed!), clock.now);
    });
  });

  group('連続記録（1日1000歩以上）', () {
    test('1000歩未満の日は記録されない', () async {
      health.setSuccess(999);
      await syncLikeHome();
      expect(c.read(streakProvider).currentStreak, 0);
    });

    test('3日続けると きのみ1個のボーナス。同じ日に何度同期しても1回だけ', () async {
      for (var day = 1; day <= 3; day++) {
        health.setSuccess(1500);
        final bonuses = await syncLikeHome();
        await syncLikeHome(); // 同じ日にもう一度（復帰を想定）
        expect(c.read(streakProvider).currentStreak, day);
        if (day == 3) {
          expect(bonuses, [StreakBonus.day3]);
        } else {
          expect(bonuses, isEmpty);
        }
        clock.nextDay();
      }
      expect(countOf('kinomi'), 1);
      expect(c.read(streakProvider).bonusClaimed3, isTrue);
    });

    test('7日続けると 7日ボーナスも付与（合計 きのみ2個）', () async {
      for (var day = 1; day <= 7; day++) {
        health.setSuccess(2000);
        await syncLikeHome();
        clock.nextDay();
      }
      expect(c.read(streakProvider).currentStreak, 7);
      expect(countOf('kinomi'), 2);
    });

    test('1日あくと 1 からやり直し、ボーナスの受け取り状態もリセット', () async {
      for (var day = 1; day <= 3; day++) {
        health.setSuccess(1500);
        await syncLikeHome();
        clock.nextDay();
      }
      clock.nextDay(); // 1日休む
      health.setSuccess(1500);
      await syncLikeHome();
      final s = c.read(streakProvider);
      expect(s.currentStreak, 1);
      expect(s.bonusClaimed3, isFalse);
    });

    test('取得失敗（0歩扱い）の日は、その日の連続は記録されない', () async {
      health.setFailure();
      await syncLikeHome();
      expect(c.read(streakProvider).currentStreak, 0);
    });
  });

  group('累計歩数（v1.0.3 方式：前日のスナップショット＋今日）', () {
    test('同じ日の中では「今日の歩数」だけが増える', () async {
      health.setSuccess(1000);
      await syncLikeHome();
      expect(c.read(totalStepsProvider), 1000);
      health.setSuccess(2500);
      await syncLikeHome();
      expect(c.read(totalStepsProvider), 2500);
    });

    test('日が変わると、前日の最後のスナップショットが累計に加わる', () async {
      health.setSuccess(3000);
      await syncLikeHome();
      clock.nextDay();
      health.setSuccess(400);
      await syncLikeHome();
      expect(c.read(totalStepsProvider), 3400);
      expect(c.read(sharedPreferencesProvider).getInt('lifetime_steps_total'),
          3000);
    });

    test('同じ日に何度同期しても、前日分は1回だけ加わる', () async {
      health.setSuccess(3000);
      await syncLikeHome();
      clock.nextDay();
      health.setSuccess(100);
      await syncLikeHome();
      await syncLikeHome();
      await syncLikeHome();
      expect(c.read(sharedPreferencesProvider).getInt('lifetime_steps_total'),
          3000);
    });
  });

  group('権限状態（HealthPermissionNotifier）', () {
    test('初期値は unknown、check で実際の状態になる', () async {
      health.permissionStatus = HealthPermissionStatus.denied;
      expect(c.read(healthPermissionProvider), HealthPermissionStatus.unknown);
      await c.read(healthPermissionProvider.notifier).check();
      expect(c.read(healthPermissionProvider), HealthPermissionStatus.denied);
      expect(health.requestPermissionCalls, 0);
    });

    test('request で許可されれば granted', () async {
      health.permissionStatus = HealthPermissionStatus.denied;
      health.requestResult = HealthPermissionStatus.granted;
      final r = await c.read(healthPermissionProvider.notifier).request();
      expect(r, HealthPermissionStatus.granted);
      expect(c.read(healthPermissionProvider), HealthPermissionStatus.granted);
    });

    test('request は同時に呼ばれても1回だけ実行される', () async {
      final n = c.read(healthPermissionProvider.notifier);
      await Future.wait([n.request(), n.request()]);
      expect(health.requestPermissionCalls, 1);
    });

    test('ensureAuthorized：許可済みなら request しない', () async {
      health.permissionStatus = HealthPermissionStatus.granted;
      await c.read(healthPermissionProvider.notifier).ensureAuthorized();
      expect(health.requestPermissionCalls, 0);
    });

    test('ensureAuthorized：未許可なら1回 request する', () async {
      health.permissionStatus = HealthPermissionStatus.denied;
      health.requestResult = HealthPermissionStatus.permanentlyDenied;
      await c.read(healthPermissionProvider.notifier).ensureAuthorized();
      expect(health.requestPermissionCalls, 1);
      expect(c.read(healthPermissionProvider),
          HealthPermissionStatus.permanentlyDenied);
    });
  });
}
