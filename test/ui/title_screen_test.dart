// Phase 1a 手順12：タイトル画面（2回目以降は素早くホームへ）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/screens/home_screen.dart';
import 'package:walk_pet/presentation/screens/title_screen.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  late FakeClock clock;
  setUp(() => clock = FakeClock(DateTime(2026, 12, 9, 10))..install());
  tearDown(() => clock.uninstall());

  Future<ProviderContainer> pumpTitle(
    WidgetTester tester, {
    required bool onboardingDoneAtLaunch,
    bool? autoAdvance,
  }) async {
    mockAdsPlatformChannel();
    final prefs = await preparePrefs({
      if (onboardingDoneAtLaunch) 'onboarding_completed': true,
      'intro_shown': true,
    });
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        // Phase 2a：ホームは新しいゲーム画面になった。この試験は旧ホーム
        // （比較用に残す画面）の表示と操作を確かめる（新しいホームは test/phase2）
        useOldHomeProvider.overrideWith((ref) => true),
        healthRepositoryProvider.overrideWithValue(
          FakeHealthRepository(steps: 100),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(
            home: TitleScreen(
              autoAdvance:
                  autoAdvance ?? ref.read(onboardingCompletedAtLaunchProvider),
            ),
          ),
        ),
      ),
    );
    return container;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('2回目以降の起動：1秒以内に自動でホームへ', (tester) async {
    await pumpTitle(tester, onboardingDoneAtLaunch: true);
    expect(find.text('あるくペット'), findsOneWidget);
    await tester.pump(TitleScreen.autoAdvanceDelay);
    await settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(TitleScreen), findsNothing);
  });

  testWidgets('2回目以降の起動：タップするとすぐホームへ（二重に開かない）', (tester) async {
    await pumpTitle(tester, onboardingDoneAtLaunch: true);
    await tester.tap(find.text('あるくペット'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('START'), warnIfMissed: false);
    await tester.pump(TitleScreen.autoAdvanceDelay);
    await settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('はじめての起動（案内を見た直後）：自動では進まず、START でホームへ', (tester) async {
    final c = await pumpTitle(tester, onboardingDoneAtLaunch: false);
    // 案内を終えた（起動時点では未完了だった）
    await c.read(onboardingCompletedProvider.notifier).complete();
    expect(c.read(onboardingCompletedAtLaunchProvider), isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(find.byType(TitleScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    await tester.tap(find.text('START'));
    await settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
  });
}
