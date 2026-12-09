// Phase 1a 手順2：テスト基盤そのものの動作確認。
//
// - AppClock / FakeClock で時刻を差し替えられること
// - 本番コードの日付判定が AppClock を通っていること
// - FakeHealthRepository で 成功・失敗・0歩・遅延・並行実行 を再現できること
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/core/clock.dart';
import 'package:walk_pet/data/models/daily_reward_state.dart';
import 'package:walk_pet/data/models/health_permission_status.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/models/streak_state.dart';
import 'package:walk_pet/data/models/pet_emotion.dart';
import 'package:walk_pet/domain/services/emotion_service.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';

void main() {
  group('AppClock', () {
    tearDown(AppClock.reset);

    test('差し替えていなければ実際の現在時刻に近い値を返す', () {
      final before = DateTime.now();
      final now = AppClock.now();
      final after = DateTime.now();
      expect(now.isBefore(before), isFalse);
      expect(now.isAfter(after), isFalse);
    });

    test('setForTesting で固定でき、reset で戻る', () {
      final fixed = DateTime(2026, 1, 2, 3, 4, 5);
      AppClock.setForTesting(() => fixed);
      expect(AppClock.now(), fixed);
      AppClock.reset();
      expect(AppClock.now(), isNot(fixed));
    });
  });

  group('FakeClock', () {
    late FakeClock clock;
    setUp(() {
      clock = FakeClock(DateTime(2026, 12, 9, 23, 59));
      clock.install();
    });
    tearDown(() => clock.uninstall());

    test('日付の変更（23:59 → 翌 0:01）を再現できる', () {
      expect(ymd(AppClock.now()), '2026-12-09');
      clock.advance(const Duration(minutes: 2));
      expect(ymd(AppClock.now()), '2026-12-10');
    });

    test('時刻を過去に戻せる（端末時刻の変更の再現）', () {
      clock.setTo(DateTime(2026, 12, 1, 12));
      expect(ymd(AppClock.now()), '2026-12-01');
    });

    test('DailyRewardState の「今日」が FakeClock に従う', () {
      final state = DailyRewardState.today();
      expect(state.date, '2026-12-09');
      expect(state.isToday, isTrue);
      clock.nextDay();
      expect(state.isToday, isFalse);
      expect(DailyRewardState.today().date, '2026-12-10');
    });

    test('StreakState の今日・昨日の判定が FakeClock に従う', () {
      expect(StreakState.isToday('2026-12-09'), isTrue);
      expect(StreakState.isYesterday('2026-12-08'), isTrue);
      clock.nextDay();
      expect(StreakState.isYesterday('2026-12-09'), isTrue);
    });

    test('変身期限の判定が FakeClock に従う', () {
      final pet = Pet.defaultPet.copyWith(
        form: PetForm.fairy,
        formUntilDate: DateTime(2026, 12, 12, 23, 59).toIso8601String(),
      );
      expect(pet.isFormExpired, isFalse);
      clock.setTo(DateTime(2026, 12, 13, 0, 0));
      expect(pet.isFormExpired, isTrue);
    });

    test('感情（最終ごはんからの経過時間）の判定が FakeClock に従う', () {
      final fedAt = clock.now;
      expect(EmotionService.resolve(fedAt), PetEmotion.happy);
      clock.advance(const Duration(hours: 2));
      expect(EmotionService.resolve(fedAt), PetEmotion.normal);
      clock.advance(const Duration(hours: 5));
      expect(EmotionService.resolve(fedAt), PetEmotion.hungry);
    });
  });

  group('FakeHealthRepository', () {
    late FakeClock clock;
    setUp(() {
      clock = FakeClock(DateTime(2026, 12, 9, 10));
      clock.install();
    });
    tearDown(() => clock.uninstall());

    test('取得成功：指定した歩数と今日の日付を返す', () async {
      final health = FakeHealthRepository(steps: 4321);
      final s = await health.getTodaySteps();
      expect(s.steps, 4321);
      expect(s.loadFailed, isFalse);
      expect(s.date, '2026-12-09');
    });

    test('取得失敗：実装と同じく steps=0・loadFailed=true を返す', () async {
      final health = FakeHealthRepository(outcome: FakeStepOutcome.failure);
      final s = await health.getTodaySteps();
      expect(s.steps, 0);
      expect(s.loadFailed, isTrue);
    });

    test('実際の0歩は、失敗と区別して loadFailed=false で返す', () async {
      final health = FakeHealthRepository(steps: 0);
      final s = await health.getTodaySteps();
      expect(s.steps, 0);
      expect(s.loadFailed, isFalse);
    });

    test('結果を1回分ずつ予約できる（成功→失敗→成功）', () async {
      final health = FakeHealthRepository(steps: 100)
        ..enqueue(FakeStepOutcome.success, steps: 1000)
        ..enqueue(FakeStepOutcome.failure);
      expect((await health.getTodaySteps()).steps, 1000);
      expect((await health.getTodaySteps()).loadFailed, isTrue);
      expect((await health.getTodaySteps()).steps, 100);
      expect(health.getTodayStepsCalls, 3);
    });

    test('遅延を再現でき、同時に実行された数を数えられる', () async {
      final health =
          FakeHealthRepository(steps: 10, delay: const Duration(milliseconds: 20));
      await Future.wait([health.getTodaySteps(), health.getTodaySteps()]);
      expect(health.maxConcurrent, 2);
      expect(health.inFlight, 0);
    });

    test('日付は呼び出した時点の AppClock に従う', () async {
      final health = FakeHealthRepository(steps: 1);
      clock.nextDay();
      expect((await health.getTodaySteps()).date, '2026-12-10');
    });

    test('権限：check は設定値を返し、request 後は requestResult に変わる', () async {
      final health = FakeHealthRepository(
        permissionStatus: HealthPermissionStatus.denied,
        requestResult: HealthPermissionStatus.granted,
      );
      expect(await health.checkPermissionStatus(), HealthPermissionStatus.denied);
      expect(await health.requestPermission(), HealthPermissionStatus.granted);
      expect(await health.checkPermissionStatus(), HealthPermissionStatus.granted);
      expect(health.requestPermissionCalls, 1);
    });
  });
}
