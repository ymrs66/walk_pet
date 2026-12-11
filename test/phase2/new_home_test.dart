// Phase 2a：新しいホーム（ゲーム画面）の表示。小さい画面・大きい文字でもはみ出さない。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/asset_gallery_screen.dart';
import 'package:walk_pet/domain/services/ads_bootstrap_service.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/screens/home_screen.dart';
import 'package:walk_pet/presentation/widgets/ads/anchored_banner_ad.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  late FakeClock clock;

  setUp(() {
    clock = FakeClock(DateTime(2026, 12, 11, 12))..install();
  });
  tearDown(() => clock.uninstall());

  Future<void> pumpHome(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double scale = 1,
    FakeHealthRepository? health,
    DayPhase? phase,
    bool reduceMotion = false,
    Widget? home,
  }) async {
    mockAdsPlatformChannel();
    final prefs = await preparePrefs({
      'onboarding_completed': true,
      'intro_shown': true,
      'pet_data': jsonEncode({
        'id': 'pet_001',
        'name': 'ＷＷＷＷＷＷＷＷＷＷ',
        'exp': 6,
        'stage': 1,
      }),
    });
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          healthRepositoryProvider.overrideWithValue(
            health ?? FakeHealthRepository(steps: 3500),
          ),
          if (phase != null) dayPhaseOverrideProvider.overrideWith((ref) => phase),
        ],
        child: MaterialApp(
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: reduceMotion,
            ),
            child: child!,
          ),
          home: home ?? const HomeScreen(),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // 自動で届いたおみやげのまとめ（Phase 1c）を閉じる
    if (find.text('やったー！').evaluate().isNotEmpty) {
      await tester.tap(find.text('やったー！'));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  for (final c in [
    (const Size(320, 568), 1.0),
    (const Size(360, 640), 1.3),
    (const Size(390, 844), 1.0),
    (const Size(430, 932), 2.0),
  ]) {
    testWidgets(
      '${c.$1.width.toInt()}×${c.$1.height.toInt()} 文字${(c.$2 * 100).toInt()}%：'
      'スクロールなしで歩数・ペット・ボタン・ナビが収まる',
      (tester) async {
        await pumpHome(tester, size: c.$1, scale: c.$2);
        expect(tester.takeException(), isNull);
        expect(find.text('3,500'), findsOneWidget);
        expect(find.byType(LivelyPet), findsOneWidget);
        for (final label in ['ごはん', 'おみやげ', 'なかま', 'ホーム', '図鑑', 'きろく']) {
          final r = tester.getRect(find.text(label).first);
          expect(r.bottom, lessThanOrEqualTo(c.$1.height), reason: label);
          expect(r.right, lessThanOrEqualTo(c.$1.width), reason: label);
        }
      },
    );
  }

  // バナーの場所を最初から取っておく（Phase 2）。小さい画面でも主なボタンがバナー・ナビより上に
  // 収まり、スクロールしないと押せないことがない
  for (final c in [
    (const Size(320, 568), 1.0),
    (const Size(360, 640), 1.3),
  ]) {
    testWidgets(
      'バナーあり ${c.$1.width.toInt()}×${c.$1.height.toInt()} 文字${(c.$2 * 100).toInt()}%：'
      'ボタンはバナーより上（重ならない）',
      (tester) async {
        AdsBootstrapService.adsAllowed.value = true;
        addTearDown(() => AdsBootstrapService.adsAllowed.value = false);
        await pumpHome(
          tester,
          size: c.$1,
          scale: c.$2,
          home: GameHomeShell(
            adsReady: true,
            onWatchRewarded: () async {},
            onShowSouvenirs: () async {},
            onRequestPermission: () async {},
          ),
        );
        expect(tester.takeException(), isNull);
        final bannerTop = tester.getRect(find.byType(AnchoredBannerAd)).top;
        expect(
          tester.getSize(find.byType(AnchoredBannerAd)).height,
          greaterThan(50),
          reason: '読み込む前から場所を取る',
        );
        for (final label in ['ごはん', 'おみやげ', '動画で食材', 'なかま']) {
          final r = tester.getRect(find.text(label).first);
          expect(r.bottom, lessThanOrEqualTo(bannerTop), reason: label);
        }
      },
    );
  }

  testWidgets('歩数を取得できなかった：0 歩ではなく「？」', (tester) async {
    await pumpHome(
      tester,
      health: FakeHealthRepository(outcome: FakeStepOutcome.failure),
    );
    expect(find.text('？'), findsWidgets);
    expect(find.text('歩数を取得できませんでした'), findsOneWidget);
    expect(find.text('0'), findsNothing);
  });

  for (final p in DayPhase.values) {
    testWidgets('時間帯の背景：${p.label}（夜はねむる Zz）', (tester) async {
      await pumpHome(tester, phase: p);
      expect(tester.takeException(), isNull);
      expect(find.byType(DayBackground), findsOneWidget);
      expect(
        find.text('Z z'),
        p == DayPhase.night ? findsOneWidget : findsNothing,
      );
    });
  }

  for (final tab in ['図鑑', 'きろく', 'もちもの']) {
    testWidgets('タブ：$tab を開ける（はみ出さない）', (tester) async {
      await pumpHome(tester, size: const Size(360, 740));
      await tester.tap(find.text(tab).last);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      if (tab == 'きろく') {
        expect(find.text('この 7 日間'), findsOneWidget);
      }
      if (tab == '図鑑') expect(find.textContaining('図鑑  '), findsOneWidget);
    });
  }

  testWidgets('開発用の素材の一覧：狭い画面でもはみ出さない（48・128・200 は横にスクロール）', (
    tester,
  ) async {
    // エミュレーター（幅 412）で右がはみ出していた
    await pumpHome(tester, size: const Size(360, 740));
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => const AssetGalleryScreen()));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('素材の一覧'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('動きを減らす設定：待機の動きを止めても表示できる', (tester) async {
    await pumpHome(tester, reduceMotion: true);
    await tester.tap(find.byType(LivelyPet));
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
  });
}
