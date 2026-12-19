// 大きい文字・小さい画面で、初回案内が切れない（報告書 132 の残課題・134）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/onboarding_screen.dart';
import 'package:walk_pet/presentation/widgets/home/home_dialogs.dart';

import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  for (final scale in [1.0, 2.0, 3.1]) {
    testWidgets('初回の案内とあいさつ：文字 $scale 倍・320×568 で、はみ出さず最後まで読める', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(320, 568)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prefs = await preparePrefs();
      Widget app(Widget home) => ProviderScope(
        key: UniqueKey(),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          healthRepositoryProvider.overrideWithValue(
            FakeHealthRepository(steps: 0),
          ),
        ],
        child: MaterialApp(
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(
              c,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: home,
        ),
      );
      await tester.pumpWidget(app(const OnboardingScreen()));
      await tester.ensureVisible(find.text('はじめる'));
      await tester.pumpWidget(
        app(
          Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () =>
                  showIntroIfNeeded(context, ref, isMounted: () => true),
              child: const Text('go'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      final button = find.text('わかった！');
      await tester.drag(
        find.byType(SingleChildScrollView).last,
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.textContaining('今日中にペットに')).dy,
        lessThanOrEqualTo(tester.getTopLeft(button).dy),
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('はじめまして！'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
