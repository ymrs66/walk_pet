// Phase 1a 手順3：現行動作の保護（ホーム画面の状態）
//
// home_screen.dart の分割（手順7）の前後で表示が変わらないことを確かめるための基準。
// 本物の HomeScreen を、保存先・ヘルスケア・広告チャンネルだけ差し替えて表示する。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/models/health_permission_status.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/screens/home_screen.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  late FakeClock clock;

  setUp(() {
    clock = FakeClock(DateTime(2026, 12, 9, 10))..install();
  });
  tearDown(() => clock.uninstall());

  Future<void> pumpHome(
    WidgetTester tester, {
    required FakeHealthRepository health,
    Map<String, Object> extraPrefs = const {},
  }) async {
    mockAdsPlatformChannel();
    final prefs = await preparePrefs({
      'onboarding_completed': true,
      'intro_shown': true, // 初回の説明ダイアログを出さない
      ...extraPrefs,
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
          healthRepositoryProvider.overrideWithValue(health),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    // initState の非同期処理（変身チェック → 権限 → 歩数 → 連続記録 → 広告）を進める
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('状態1：権限が未許可 → 許可を求めるカードを表示し、歩数は取得しない',
      (tester) async {
    final health = FakeHealthRepository(
        permissionStatus: HealthPermissionStatus.denied);
    await pumpHome(tester, health: health);

    expect(find.text('歩数データを使うと、\nペットが成長します'), findsOneWidget);
    expect(find.text('許可する'), findsOneWidget);
    expect(find.text('あとで'), findsOneWidget);
    expect(find.text('きょうのおさんぽ'), findsNothing);
    expect(health.requestPermissionCalls, 0, reason: 'ホームでは check のみ');
  });

  testWidgets('状態2：歩数の取得に失敗 → 失敗の案内、報酬ボタンは出さない', (tester) async {
    final health = FakeHealthRepository(outcome: FakeStepOutcome.failure);
    await pumpHome(tester, health: health);

    expect(find.text('きょうのおさんぽ'), findsOneWidget);
    expect(find.text('歩数を取得できませんでした'), findsOneWidget);
    expect(find.text('もう一度確認'), findsOneWidget);
    expect(find.text('受け取る'), findsNothing);
  });

  testWidgets('状態3：0歩 → 0 歩、報酬はすべて未到達', (tester) async {
    final health = FakeHealthRepository(steps: 0);
    await pumpHome(tester, health: health);

    expect(find.text('0 歩'), findsOneWidget);
    expect(find.text('🔒 未到達'), findsNWidgets(4));
    expect(find.text('受け取る'), findsNothing);
  });

  testWidgets('状態4：3500歩 → きのみ・にんじん が自動で届き、まとめて表示する', (tester) async {
    final health = FakeHealthRepository(steps: 3500);
    await pumpHome(tester, health: health);

    // Phase 1c：受け取りボタンではなく、同期で自動で届く（おさんぽのおみやげ）
    expect(find.text('おさんぽのおみやげ'), findsOneWidget);
    expect(find.textContaining('きのみ ×1'), findsOneWidget);
    expect(find.textContaining('にんじん ×1'), findsOneWidget);
    await tester.tap(find.text('やったー！'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('3500 歩'), findsOneWidget);
    expect(find.text('受け取る'), findsNothing);
    expect(find.text('✓ 受取済み'), findsNWidgets(2));
    expect(find.text('🔒 未到達'), findsNWidgets(2));
  });

  testWidgets('状態5：今日 きのみ を受け取り済み → 受取済み表示', (tester) async {
    final health = FakeHealthRepository(steps: 1500);
    await pumpHome(tester, health: health, extraPrefs: {
      'reward_state_data': jsonEncode({
        'date': '2026-12-09',
        'claimedRewardIds': ['kinomi'],
      }),
    });

    expect(find.text('✓ 受取済み'), findsOneWidget);
    expect(find.text('受け取る'), findsNothing);
    expect(find.text('🔒 未到達'), findsNWidgets(3));
  });

  testWidgets('状態6：変身中 → 変身の名前と残り日数、個体名を表示', (tester) async {
    final health = FakeHealthRepository(steps: 100);
    await pumpHome(tester, health: health, extraPrefs: {
      'pet_data': jsonEncode({
        'id': 'pet_001',
        'name': 'もちこ',
        'exp': 6,
        'stage': 1,
        'form': 1, // fairy
        'formUntilDate':
            DateTime(2026, 12, 11, 12).toIso8601String(), // 2日と2時間後
      }),
    });

    expect(find.text('もちこ'), findsOneWidget);
    expect(find.text('変身中：かわいい妖精'), findsOneWidget);
    expect(find.text('変身はあと2日'), findsOneWidget);
  });

  testWidgets('状態7：変身の期限切れ → 元の姿に戻り、お知らせを表示', (tester) async {
    final health = FakeHealthRepository(steps: 100);
    await pumpHome(tester, health: health, extraPrefs: {
      'pet_data': jsonEncode({
        'id': 'pet_001',
        'name': 'ぴよすけ',
        'exp': 6,
        'stage': 1,
        'form': 2,
        'formUntilDate': DateTime(2026, 12, 9, 9).toIso8601String(),
      }),
    });

    expect(find.text('ぴよすけは元の姿に戻りました'), findsOneWidget);
    expect(find.textContaining('変身中'), findsNothing);
    expect(find.text('ひよこ'), findsWidgets);
  });
}
