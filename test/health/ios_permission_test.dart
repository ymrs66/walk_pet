// Phase 1a 手順8：iOS のヘルスケア権限の判定
//
// HealthKit は読み取りの許可・不許可をアプリに教えない（hasPermissions が null）。
// - それだけを理由に「未許可」にしない
// - 許可を求めたことがあれば「要求済み（requested）」として歩数の取得を試みる
// - 実際の0歩・取得失敗・権限不明を、画面で区別できる範囲で区別する
// - Android の判定は変えない
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/datasources/health_datasource.dart';
import 'package:walk_pet/data/models/health_permission_status.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/screens/home_screen.dart';
import 'package:walk_pet/presentation/widgets/home/step_section.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  late FakeClock clock;
  setUp(() => clock = FakeClock(DateTime(2026, 12, 9, 10))..install());
  tearDown(() => clock.uninstall());

  group('プラグインの結果の読み替え', () {
    test('hasPermissions：iOS の null は「判定不可」、false は未許可', () {
      expect(
        HealthDatasource.interpretHasPermissions(null, isIOS: true),
        HealthPermissionStatus.notDetermined,
      );
      expect(
        HealthDatasource.interpretHasPermissions(true, isIOS: true),
        HealthPermissionStatus.granted,
      );
      expect(
        HealthDatasource.interpretHasPermissions(false, isIOS: true),
        HealthPermissionStatus.denied,
      );
    });

    test('hasPermissions：Android は従来どおり（true 以外は未許可）', () {
      expect(
        HealthDatasource.interpretHasPermissions(true, isIOS: false),
        HealthPermissionStatus.granted,
      );
      expect(
        HealthDatasource.interpretHasPermissions(false, isIOS: false),
        HealthPermissionStatus.denied,
      );
      expect(
        HealthDatasource.interpretHasPermissions(null, isIOS: false),
        HealthPermissionStatus.denied,
      );
    });

    test('requestAuthorization：iOS の true は「要求済み」、Android の true は「許可」', () {
      expect(
        HealthDatasource.interpretRequestResult(true, isIOS: true),
        HealthPermissionStatus.requested,
      );
      expect(
        HealthDatasource.interpretRequestResult(true, isIOS: false),
        HealthPermissionStatus.granted,
      );
      expect(
        HealthDatasource.interpretRequestResult(false, isIOS: true),
        HealthPermissionStatus.denied,
      );
      expect(
        HealthDatasource.interpretRequestResult(false, isIOS: false),
        HealthPermissionStatus.denied,
      );
    });

    test('歩数の取得を試みてよい状態は「許可」と「要求済み」だけ', () {
      final can = HealthPermissionStatus.values
          .where((s) => s.canReadSteps)
          .toSet();
      expect(can, {
        HealthPermissionStatus.granted,
        HealthPermissionStatus.requested,
      });
    });
  });

  group('HealthPermissionNotifier（iOS の判定不可の扱い）', () {
    Future<ProviderContainer> container(
      FakeHealthRepository h, {
      bool onboardingCompleted = false,
    }) async {
      final prefs = await preparePrefs({
        if (onboardingCompleted) 'onboarding_completed': true,
      });
      return createContainer(prefs: prefs, health: h);
    }

    test('オンボーディング完了済み（= 一度許可を求めた）なら「要求済み」', () async {
      final h = FakeHealthRepository(
        permissionStatus: HealthPermissionStatus.notDetermined,
      );
      final c = await container(h, onboardingCompleted: true);
      await c.read(healthPermissionProvider.notifier).check();
      expect(
        c.read(healthPermissionProvider),
        HealthPermissionStatus.requested,
      );
    });

    test('一度も求めていなければ「未許可」（許可カードを出す）', () async {
      final h = FakeHealthRepository(
        permissionStatus: HealthPermissionStatus.notDetermined,
      );
      final c = await container(h);
      await c.read(healthPermissionProvider.notifier).check();
      expect(c.read(healthPermissionProvider), HealthPermissionStatus.denied);
    });

    test('この起動中に許可を求めた後は、確認しても「要求済み」のまま', () async {
      final h = FakeHealthRepository(
        permissionStatus: HealthPermissionStatus.notDetermined,
        requestResult: HealthPermissionStatus.requested,
      );
      final c = await container(h);
      final r = await c.read(healthPermissionProvider.notifier).request();
      expect(r, HealthPermissionStatus.requested);
      h.permissionStatus = HealthPermissionStatus.notDetermined;
      await c.read(healthPermissionProvider.notifier).check();
      expect(
        c.read(healthPermissionProvider),
        HealthPermissionStatus.requested,
      );
    });

    test('ensureAuthorized：要求済みなら、もう一度求めない', () async {
      final h = FakeHealthRepository(
        permissionStatus: HealthPermissionStatus.notDetermined,
      );
      final c = await container(h, onboardingCompleted: true);
      await c.read(healthPermissionProvider.notifier).ensureAuthorized();
      expect(h.requestPermissionCalls, 0);
    });

    test('Android の状態はそのまま（読み替えない）', () async {
      for (final s in [
        HealthPermissionStatus.granted,
        HealthPermissionStatus.denied,
        HealthPermissionStatus.permanentlyDenied,
        HealthPermissionStatus.unavailable,
        HealthPermissionStatus.updateRequired,
        HealthPermissionStatus.error,
      ]) {
        final h = FakeHealthRepository(permissionStatus: s);
        final c = await container(h, onboardingCompleted: true);
        await c.read(healthPermissionProvider.notifier).check();
        expect(c.read(healthPermissionProvider), s);
      }
    });
  });

  group('同期（要求済みなら歩数の取得を試みる）', () {
    test('要求済み → 歩数を取得し、累計・連続記録が進む', () async {
      final h = FakeHealthRepository(
        steps: 1500,
        permissionStatus: HealthPermissionStatus.notDetermined,
      );
      final prefs = await preparePrefs({'onboarding_completed': true});
      final c = createContainer(prefs: prefs, health: h);
      c.listen(stepProvider, (_, _) {});
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      expect(c.read(totalStepsProvider), 1500);
      expect(c.read(streakProvider).currentStreak, 1);
    });

    test('要求済みで取得失敗 → 失敗として扱う（0歩として保存しない）', () async {
      final h = FakeHealthRepository(
        outcome: FakeStepOutcome.failure,
        permissionStatus: HealthPermissionStatus.notDetermined,
      );
      final prefs = await preparePrefs({'onboarding_completed': true});
      final c = createContainer(prefs: prefs, health: h);
      c.listen(stepProvider, (_, _) {});
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      expect(prefs.containsKey('daily_step_snapshot_value'), isFalse);
    });
  });

  group('ホーム画面の表示', () {
    Future<void> pumpHome(WidgetTester tester, FakeHealthRepository h) async {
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
            healthRepositoryProvider.overrideWithValue(h),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('iOS 要求済み・歩数あり → 歩数を表示、許可カードも案内も出さない', (tester) async {
      await pumpHome(
        tester,
        FakeHealthRepository(
          steps: 1200,
          permissionStatus: HealthPermissionStatus.notDetermined,
        ),
      );
      expect(find.text('1200 歩'), findsOneWidget);
      expect(find.text('許可する'), findsNothing);
      expect(find.text(iosZeroStepsHint), findsNothing);
    });

    testWidgets('iOS 要求済み・0歩 → 0歩を表示し、設定を確かめる案内を小さく出す（操作は止めない）', (
      tester,
    ) async {
      await pumpHome(
        tester,
        FakeHealthRepository(
          steps: 0,
          permissionStatus: HealthPermissionStatus.notDetermined,
        ),
      );
      expect(find.text('0 歩'), findsOneWidget);
      expect(find.text(iosZeroStepsHint), findsOneWidget);
      expect(find.text('許可する'), findsNothing);
    });

    testWidgets('iOS 要求済み・取得失敗 → 失敗の案内（0歩の案内ではない）', (tester) async {
      await pumpHome(
        tester,
        FakeHealthRepository(
          outcome: FakeStepOutcome.failure,
          permissionStatus: HealthPermissionStatus.notDetermined,
        ),
      );
      expect(find.text('歩数を取得できませんでした'), findsOneWidget);
      expect(find.text(iosZeroStepsHint), findsNothing);
    });

    testWidgets('Android 許可済み・0歩 → iOS の案内は出さない', (tester) async {
      await pumpHome(
        tester,
        FakeHealthRepository(
          steps: 0,
          permissionStatus: HealthPermissionStatus.granted,
        ),
      );
      expect(find.text('0 歩'), findsOneWidget);
      expect(find.text(iosZeroStepsHint), findsNothing);
    });
  });
}
