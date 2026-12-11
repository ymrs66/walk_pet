// Phase 1a 手順10：基本アニメーションと、画面サイズ・文字サイズの確認
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/models/pet_emotion.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/screens/home_screen.dart';
import 'package:walk_pet/presentation/widgets/animated_pet.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

Widget _host({int count = -1, bool disableAnimations = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: disableAnimations),
    child: Scaffold(
      body: Center(
        child: AnimatedPet(
          pet: Pet.defaultPet,
          emotion: PetEmotion.normal,
          size: 180,
          celebrationCount: count,
        ),
      ),
    ),
  ),
);

AnimatedPetState _state(WidgetTester t) =>
    t.state<AnimatedPetState>(find.byType(AnimatedPet));

void main() {
  late FakeClock clock;
  setUp(() => clock = FakeClock(DateTime(2026, 12, 9, 10))..install());
  tearDown(() => clock.uninstall());

  group('ペットの大きさ', () {
    test('画面の幅に合わせて 150〜200px', () {
      expect(AnimatedPet.sizeFor(240), 150); // とても狭い
      expect(AnimatedPet.sizeFor(300), 165);
      expect(AnimatedPet.sizeFor(340), closeTo(187, 0.1));
      expect(AnimatedPet.sizeFor(500), 200); // 広くても 200 まで
    });
  });

  group('アニメーション', () {
    testWidgets('ふだんは呼吸している', (tester) async {
      await tester.pumpWidget(_host());
      await tester.pump(const Duration(milliseconds: 100));
      expect(_state(tester).isBreathing, isTrue);
    });

    testWidgets('30秒呼吸したら休み、タップするとまた呼吸する（電池の節約）', (tester) async {
      await tester.pumpWidget(_host());
      await tester.pump(const Duration(seconds: 29));
      expect(_state(tester).isBreathing, isTrue);
      await tester.pump(const Duration(seconds: 2));
      expect(_state(tester).isBreathing, isFalse);
      expect(_state(tester).isResting, isTrue);
      await tester.tap(find.byKey(const Key('animated_pet')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_state(tester).isBreathing, isTrue);
      await tester.pump(const Duration(seconds: 31));
      expect(_state(tester).isBreathing, isFalse);
    });

    testWidgets('休んでいても、アプリに戻ると呼吸を再開する', (tester) async {
      await tester.pumpWidget(_host());
      await tester.pump(const Duration(seconds: 31));
      expect(_state(tester).isBreathing, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_state(tester).isBreathing, isTrue);
    });

    testWidgets('休んでいても、目標に到達したら喜んで、また呼吸する', (tester) async {
      await tester.pumpWidget(_host(count: 0));
      await tester.pump(const Duration(seconds: 31));
      expect(_state(tester).isBreathing, isFalse);
      await tester.pumpWidget(_host(count: 1));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_state(tester).isCelebrating, isTrue);
      expect(_state(tester).isBreathing, isTrue);
    });

    testWidgets('バックグラウンドで止まり、戻ると再開する', (tester) async {
      await tester.pumpWidget(_host());
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(_state(tester).isBreathing, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_state(tester).isBreathing, isTrue);
    });

    testWidgets('別の画面が上に重なると、タイマーが止まる（TickerMode）', (tester) async {
      await tester.pumpWidget(_host());
      await tester.pump();
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.push(MaterialPageRoute(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();
      // 上の画面が全面を覆うと、下の画面の Ticker は TickerMode で止まる。
      // pumpAndSettle が終わる（= 描画が要求され続けない）ことが、その確認になる。
      expect(find.byType(AnimatedPet, skipOffstage: false), findsOneWidget);
      nav.pop();
      await tester.pump(const Duration(milliseconds: 400));
      expect(_state(tester).isBreathing, isTrue);
    });

    testWidgets('タップすると軽くジャンプし、すぐ終わる', (tester) async {
      await tester.pumpWidget(_host());
      await tester.tap(find.byKey(const Key('animated_pet')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_state(tester).isJumping, isTrue);
      await tester.pump(const Duration(milliseconds: 500));
      expect(_state(tester).isJumping, isFalse);
    });

    testWidgets('到達済みの目標が増えたら喜ぶ（きらきら）', (tester) async {
      await tester.pumpWidget(_host(count: 1));
      await tester.pump();
      expect(_state(tester).isCelebrating, isFalse, reason: '最初の表示では喜ばない');
      await tester.pumpWidget(_host(count: 2));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_state(tester).isCelebrating, isTrue);
      expect(find.byKey(const Key('pet_sparkle')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(_state(tester).isCelebrating, isFalse);
      expect(find.byKey(const Key('pet_sparkle')), findsNothing);
    });

    testWidgets('歩数がわからない間（-1）をはさんでも、増えたときだけ喜ぶ', (tester) async {
      await tester.pumpWidget(_host(count: 1));
      await tester.pumpWidget(_host(count: -1));
      await tester.pumpWidget(_host(count: 1));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_state(tester).isCelebrating, isFalse);
      await tester.pumpWidget(_host(count: -1));
      await tester.pumpWidget(_host(count: 2));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_state(tester).isCelebrating, isTrue);
    });

    testWidgets('減ったとき（日付が変わった）は喜ばない', (tester) async {
      await tester.pumpWidget(_host(count: 3));
      await tester.pumpWidget(_host(count: 0));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_state(tester).isCelebrating, isFalse);
    });

    testWidgets('「アニメーションを減らす」設定では、呼吸もジャンプもしない', (tester) async {
      await tester.pumpWidget(_host(disableAnimations: true));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_state(tester).isBreathing, isFalse);
      await tester.tap(find.byKey(const Key('animated_pet')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_state(tester).isJumping, isFalse);
    });
  });

  group('ホーム画面：画面サイズ・文字サイズ', () {
    Future<void> pumpHome(WidgetTester tester, Size size, double scale) async {
      mockAdsPlatformChannel();
      final prefs = await preparePrefs({
        'onboarding_completed': true,
        'intro_shown': true,
        'pet_data': jsonEncode({
          'id': 'pet_001',
          'name': 'ＷＷＷＷＷＷＷＷＷＷ',
          'exp': 6,
          'stage': 1,
          'form': 2,
          'formUntilDate': '2026-12-11T12:00:00.000',
        }),
      });
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            // Phase 2a：ホームは新しいゲーム画面になった。この試験は旧ホーム
            // （比較用に残す画面）の表示と操作を確かめる（新しいホームは test/phase2）
            useOldHomeProvider.overrideWith((ref) => true),
            healthRepositoryProvider.overrideWithValue(
              FakeHealthRepository(steps: 3500),
            ),
          ],
          child: MaterialApp(
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(
                c,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const HomeScreen(),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    // 幅 320（iPhone SE 第1世代・小さい Android）〜 430（大きい iPhone）、文字 100〜200%
    for (final c in [
      (320.0, 1.0),
      (320.0, 1.5),
      (360.0, 1.3),
      (375.0, 1.0),
      (390.0, 1.0),
      (430.0, 1.0),
      (430.0, 2.0),
    ]) {
      testWidgets(
        '幅${c.$1.toInt()} × 文字${(c.$2 * 100).toInt()}%：はみ出さず、歩数・報酬ボタンが見える',
        (tester) async {
          await pumpHome(tester, Size(c.$1, 3000), c.$2);
          expect(tester.takeException(), isNull);
          // Phase 1c：おみやげは自動で届き、まとめて表示する（ダイアログもはみ出さない）
          expect(find.text('おさんぽのおみやげ'), findsOneWidget);
          await tester.tap(find.text('やったー！'));
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
          expect(find.text('3500 歩'), findsOneWidget);
          expect(find.text('✓ 受取済み'), findsNWidgets(2));
          final petSize = tester.getSize(find.byType(AnimatedPet));
          expect(petSize.width, inInclusiveRange(150, 200));
          // 受け取り済みの表示が画面の幅に収まっている
          for (var i = 0; i < 2; i++) {
            final r = tester.getRect(find.text('✓ 受取済み').at(i));
            expect(r.right, lessThanOrEqualTo(c.$1));
          }
        },
      );
    }
  });
}
