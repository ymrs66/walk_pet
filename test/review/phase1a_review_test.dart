// Phase 1a 総合レビューで追加した確認
// - 広告：通知の順番・0.8秒を過ぎた通知・二重通知・視聴中の日付変更
// - iOS：許可の再確認ボタン
// - 名前：日本語入力の変換中・データ初期化との整合
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/models/health_permission_status.dart';
import 'package:walk_pet/domain/services/rewarded_ad_limiter.dart';
import 'package:walk_pet/domain/services/rewarded_reward_flow.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/screens/home_screen.dart';

import '../helpers/fake_clock.dart';
import '../helpers/legacy_reward_flow.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  group('広告：通知の順番（RewardedAdSession）', () {
    testWidgets('報酬の通知 → 閉じる：閉じるのを待たずに「最後まで見た」', (tester) async {
      final s = RewardedAdSession();
      RewardedAdOutcome? out;
      s.result.then((o) => out = o);
      s.onEarned();
      await tester.pump();
      expect(out, RewardedAdOutcome.earned);
      s.onDismissed();
      await tester.pump(const Duration(seconds: 2));
      expect(out, RewardedAdOutcome.earned);
    });

    testWidgets('閉じる → 0.8秒以内に報酬の通知：「最後まで見た」（後から渡す処理は呼ばない）', (tester) async {
      var late = 0;
      final s = RewardedAdSession(onLateReward: () => late++);
      RewardedAdOutcome? out;
      s.result.then((o) => out = o);
      s.onDismissed();
      await tester.pump(const Duration(milliseconds: 500));
      s.onEarned();
      await tester.pump();
      expect(out, RewardedAdOutcome.earned);
      await tester.pump(const Duration(seconds: 2));
      expect(out, RewardedAdOutcome.earned);
      expect(late, 0);
    });

    testWidgets('閉じる → 0.8秒を過ぎて報酬の通知：一度「途中で閉じた」になり、後から1回だけ渡す', (tester) async {
      var late = 0;
      final s = RewardedAdSession(onLateReward: () => late++);
      RewardedAdOutcome? out;
      s.result.then((o) => out = o);
      s.onDismissed();
      await tester.pump(RewardedAdSession.lateRewardWait);
      expect(out, RewardedAdOutcome.closedWithoutReward);
      s.onEarned();
      s.onEarned(); // 同じ広告で2回届いても
      expect(late, 1);
    });

    testWidgets('報酬の通知が2回来ても、結果は1回（二重に渡さない）', (tester) async {
      var late = 0;
      final s = RewardedAdSession(onLateReward: () => late++);
      var results = 0;
      s.result.then((_) => results++);
      s.onEarned();
      s.onEarned();
      s.onDismissed();
      await tester.pump(const Duration(seconds: 2));
      expect(results, 1);
      expect(late, 0);
    });

    testWidgets('表示失敗：「失敗」。後から閉じる通知が来ても変わらない', (tester) async {
      final s = RewardedAdSession();
      RewardedAdOutcome? out;
      s.result.then((o) => out = o);
      s.onFailedToShow();
      s.onDismissed();
      await tester.pump(const Duration(seconds: 2));
      expect(out, RewardedAdOutcome.failedToShow);
    });

    testWidgets('報酬の通知が来ないまま閉じた：0.8秒後に「途中で閉じた」', (tester) async {
      final s = RewardedAdSession();
      RewardedAdOutcome? out;
      s.result.then((o) => out = o);
      s.onDismissed();
      await tester.pump(const Duration(milliseconds: 799));
      expect(out, isNull);
      await tester.pump(const Duration(milliseconds: 1));
      expect(out, RewardedAdOutcome.closedWithoutReward);
    });
  });

  group('広告：回数との組み合わせ', () {
    late FakeClock clock;
    setUp(() => clock = FakeClock(DateTime(2026, 12, 9, 23, 59))..install());
    tearDown(() => clock.uninstall());

    test('後から届いた報酬も、食材1つ・回数1つ', () async {
      final prefs = await preparePrefs();
      final limiter = RewardedAdLimiter(prefs);
      final granted = <String>[];
      final flow = legacyRewardFlow(
        limiter: limiter,
        showAd: () async => RewardedAdOutcome.closedWithoutReward,
        grantFood: (id) async => granted.add(id),
      );
      expect((await flow.run()).status, RewardFlowStatus.cancelled);
      // Phase 1b-Ads：後から届く通知には、その広告の視聴の ID が付く（最後の視聴を推測しない）
      expect((await flow.grantLateReward(flow.lastSessionId!)).status,
          RewardFlowStatus.granted);
      expect(granted.length, 1);
      expect(limiter.remainingToday, 2);
    });

    test('3回目の広告を見ている間に上限…ではなく、見始めた広告は最後まで見れば必ず渡す', () async {
      final prefs = await preparePrefs();
      final limiter = RewardedAdLimiter(prefs);
      final granted = <String>[];
      final flow = legacyRewardFlow(
        limiter: limiter,
        showAd: () async => RewardedAdOutcome.earned,
        grantFood: (id) async => granted.add(id),
      );
      await flow.run();
      await flow.run();
      await flow.run();
      // 3回目の後で遅れて届いた通知（別の広告ぶん）。
      // Phase 1b：報酬の通知は広告の視聴ごとの ID と一緒に届く（同じ視聴の報酬は 1 回だけ）
      await flow.grantLateReward('another-ad');
      expect(granted.length, 4);
      expect(limiter.remainingToday, 0);
    });

    test('Phase 1b：同じ視聴の報酬の通知が 2 回届いても、食材・回数は 1 回分だけ', () async {
      final prefs = await preparePrefs();
      final limiter = RewardedAdLimiter(prefs);
      final granted = <String>[];
      final flow = legacyRewardFlow(
        limiter: limiter,
        showAd: () async => RewardedAdOutcome.earned,
        grantFood: (id) async => granted.add(id),
      );
      expect((await flow.run()).status, RewardFlowStatus.granted);
      expect((await flow.grantLateReward(flow.lastSessionId!)).status,
          RewardFlowStatus.alreadyGranted);
      expect(granted.length, 1);
      expect(limiter.remainingToday, 2);
    });

    test('視聴中に日付が変わった：渡した日（新しい日）の1回として数える', () async {
      final prefs = await preparePrefs();
      final limiter = RewardedAdLimiter(prefs);
      final flow = legacyRewardFlow(
        limiter: limiter,
        showAd: () async {
          clock.setTo(DateTime(2026, 12, 10, 0, 1)); // 視聴中に日付が変わる
          return RewardedAdOutcome.earned;
        },
        grantFood: (_) async {},
      );
      // 前日に2回見ている
      await prefs.setInt(RewardedAdLimiter.countKey, 2);
      await prefs.setString(RewardedAdLimiter.dateKey, '2026-12-09');
      expect((await flow.run()).status, RewardFlowStatus.granted);
      expect(prefs.getString(RewardedAdLimiter.dateKey), '2026-12-10');
      expect(limiter.remainingToday, 2);
    });

    test('回数の保存の途中で落ちた（回数だけ書けた）→ 0回扱い（利用者に不利にならない）', () async {
      final prefs = await preparePrefs({
        RewardedAdLimiter.dateKey: '2026-12-08',
        RewardedAdLimiter.countKey: 1,
      });
      // 回数 → 日付の順に書くため、回数だけが新しい状態
      expect(RewardedAdLimiter(prefs).remainingToday, 3);
    });
  });

  group('iOS：許可の再確認', () {
    late FakeClock clock;
    setUp(() => clock = FakeClock(DateTime(2026, 12, 9, 10))..install());
    tearDown(() => clock.uninstall());

    testWidgets('0歩の案内の下の「もう一度確認」で、許可を求め直して歩数を取り直す', (tester) async {
      mockAdsPlatformChannel();
      final h = FakeHealthRepository(
        steps: 0,
        permissionStatus: HealthPermissionStatus.notDetermined,
      );
      final prefs = await preparePrefs({
        'onboarding_completed': true,
        'intro_shown': true,
      });
      await tester.binding.setSurfaceSize(const Size(430, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            // Phase 2a：ホームは新しいゲーム画面になった。この試験は旧ホーム
            // （比較用に残す画面）の表示と操作を確かめる（新しいホームは test/phase2）
            useOldHomeProvider.overrideWith((ref) => true),
            healthRepositoryProvider.overrideWithValue(h),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('0 歩'), findsOneWidget);
      // 利用者がヘルスケアで許可した後に押した
      h.steps = 800;
      h.requestResult = HealthPermissionStatus.requested;
      await tester.tap(find.byKey(const Key('ios_permission_retry')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(h.requestPermissionCalls, greaterThanOrEqualTo(1));
      expect(find.text('800 歩'), findsOneWidget);
    });
  });

  group('名前', () {
    late FakeClock clock;
    setUp(() => clock = FakeClock(DateTime(2026, 12, 9, 10))..install());
    tearDown(() => clock.uninstall());

    testWidgets('日本語入力の変換中は10文字を超えても切らず、確定後に10文字にする（Android・iOS）', (
      tester,
    ) async {
      mockAdsPlatformChannel();
      final prefs = await preparePrefs({
        'onboarding_completed': true,
        'intro_shown': true,
      });
      await tester.binding.setSurfaceSize(const Size(430, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            // Phase 2a：ホームは新しいゲーム画面になった。この試験は旧ホーム
            // （比較用に残す画面）の表示と操作を確かめる（新しいホームは test/phase2）
            useOldHomeProvider.overrideWith((ref) => true),
            healthRepositoryProvider.overrideWithValue(
              FakeHealthRepository(steps: 100),
            ),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.tap(find.byKey(const Key('pet_name_button')));
      await tester.pump(const Duration(milliseconds: 300));
      final field = find.byKey(const Key('rename_field'));
      final controller = tester.widget<TextField>(field).controller!;
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        controller.clear();
        debugDefaultTargetPlatformOverride = platform;
        await tester.pump();
        await tester.showKeyboard(field);
        // 「あいうえおかきくけ」＋ 変換中の「こさし」
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'あいうえおかきくけこさし',
            selection: TextSelection.collapsed(offset: 12),
            composing: TextRange(start: 9, end: 12),
          ),
        );
        await tester.pump();
        expect(controller.text, 'あいうえおかきくけこさし', reason: '変換中は切らない');
        // 変換を確定
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'あいうえおかきくけ子差し',
            selection: TextSelection.collapsed(offset: 12),
          ),
        );
        await tester.pump();
        expect(controller.text.characters.length, 10, reason: '$platform');
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('データをリセットすると、名前も「ぴよすけ」に戻る', () async {
      final prefs = await preparePrefs({
        'pet_data': jsonEncode({
          'id': 'pet_001',
          'name': 'ぴよすけ',
          'exp': 0,
          'stage': 0,
        }),
      });
      final c = createContainer(prefs: prefs, health: FakeHealthRepository());
      await c.read(gameActionsProvider).renamePet('もちこ');
      expect(c.read(petProvider).name, 'もちこ');
      await c.read(gameActionsProvider).resetAllData();
      expect(c.read(petProvider).name, 'ぴよすけ');
      final c2 = createContainer(prefs: prefs, health: FakeHealthRepository());
      expect(c2.read(petProvider).name, 'ぴよすけ');
    });
  });
}
