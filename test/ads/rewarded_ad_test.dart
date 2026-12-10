// Phase 1a 手順12：動画（リワード広告）で食材をもらう流れ
//
// 広告SDKは Windows のテストでは動かないため、「広告を表示した結果」を差し替えて確かめる。
// 実際の広告表示（最後まで見る・途中で閉じる）は実機で確認する（報告書44）。
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/domain/services/rewarded_ad_limiter.dart';
import 'package:walk_pet/domain/services/rewarded_reward_flow.dart';
import 'package:walk_pet/presentation/screens/inventory_screen.dart';

import '../helpers/fake_clock.dart';
import '../helpers/legacy_reward_flow.dart';
import '../helpers/test_harness.dart';

void main() {
  late FakeClock clock;
  late SharedPreferences prefs;
  late RewardedAdLimiter limiter;
  late List<String> granted;
  late RewardedAdOutcome nextOutcome;
  late int adShown;

  RewardedRewardFlow flow({Future<void> Function(String)? grant}) =>
      legacyRewardFlow(
        limiter: limiter,
        showAd: () async {
          adShown++;
          return nextOutcome;
        },
        grantFood: grant ?? (id) async => granted.add(id),
        random: math.Random(1),
      );

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 9, 10))..install();
    prefs = await preparePrefs();
    limiter = RewardedAdLimiter(prefs);
    granted = [];
    nextOutcome = RewardedAdOutcome.earned;
    adShown = 0;
  });
  tearDown(() => clock.uninstall());

  test('最後まで見たら食材を1つ渡し、回数を1つ使う', () async {
    final r = await flow().run();
    expect(r.status, RewardFlowStatus.granted);
    expect(granted, [r.foodId]);
    expect(RewardedRewardFlow.rewardFoods, contains(r.foodId));
    expect(limiter.remainingToday, 2);
  });

  test('途中で閉じた・表示に失敗した・未準備 → 渡さず、回数も減らない', () async {
    for (final o in [
      RewardedAdOutcome.closedWithoutReward,
      RewardedAdOutcome.failedToShow,
      RewardedAdOutcome.notReady,
    ]) {
      nextOutcome = o;
      final r = await flow().run();
      expect(r.status, isNot(RewardFlowStatus.granted), reason: '$o');
    }
    expect(granted, isEmpty);
    expect(limiter.remainingToday, 3);
  });

  test('結果ごとの状態', () async {
    final f = flow();
    nextOutcome = RewardedAdOutcome.closedWithoutReward;
    expect((await f.run()).status, RewardFlowStatus.cancelled);
    nextOutcome = RewardedAdOutcome.failedToShow;
    expect((await f.run()).status, RewardFlowStatus.failed);
    nextOutcome = RewardedAdOutcome.notReady;
    expect((await f.run()).status, RewardFlowStatus.notReady);
  });

  test('1日3回まで。4回目は広告を出さずに「上限」', () async {
    final f = flow();
    for (var i = 0; i < 3; i++) {
      expect((await f.run()).status, RewardFlowStatus.granted);
    }
    expect(limiter.remainingToday, 0);
    final r = await f.run();
    expect(r.status, RewardFlowStatus.limitReached);
    expect(adShown, 3, reason: '上限のときは広告を表示しない');
    expect(granted.length, 3);
  });

  test('失敗やキャンセルをはさんでも、受け取れるのは3回', () async {
    final f = flow();
    final seq = [
      RewardedAdOutcome.earned,
      RewardedAdOutcome.closedWithoutReward,
      RewardedAdOutcome.earned,
      RewardedAdOutcome.failedToShow,
      RewardedAdOutcome.earned,
      RewardedAdOutcome.earned,
    ];
    for (final o in seq) {
      nextOutcome = o;
      await f.run();
    }
    expect(granted.length, 3);
    expect(limiter.canWatch, isFalse);
  });

  test('日付が変わると、また3回見られる', () async {
    final f = flow();
    for (var i = 0; i < 3; i++) {
      await f.run();
    }
    expect(limiter.canWatch, isFalse);
    clock.setTo(DateTime(2026, 12, 10, 0, 1));
    expect(limiter.remainingToday, 3);
    expect((await f.run()).status, RewardFlowStatus.granted);
    expect(limiter.remainingToday, 2);
  });

  test('再起動しても、今日の回数は残る', () async {
    await flow().run();
    await flow().run();
    expect(RewardedAdLimiter(prefs).remainingToday, 1);
  });

  test('食材を渡せなかった（保存エラー）ときは、回数を減らさない', () async {
    final f = flow(grant: (_) async => throw StateError('保存エラー'));
    await expectLater(f.run(), throwsStateError);
    expect(limiter.remainingToday, 3);
  });

  test('表示中にもう一度押しても、広告は1回だけ（二重タップ）', () async {
    final gate = Completer<RewardedAdOutcome>();
    final f = legacyRewardFlow(
      limiter: limiter,
      showAd: () {
        adShown++;
        return gate.future;
      },
      grantFood: (id) async => granted.add(id),
    );
    final first = f.run();
    expect((await f.run()).status, RewardFlowStatus.busy);
    gate.complete(RewardedAdOutcome.earned);
    expect((await first).status, RewardFlowStatus.granted);
    expect(adShown, 1);
    expect(granted.length, 1);
  });

  test('壊れた値・未来の日付は0回として扱う（見られなくならない）', () async {
    await prefs.setString(RewardedAdLimiter.dateKey, '2026-12-09');
    await prefs.setString(RewardedAdLimiter.countKey, 'abc');
    expect(limiter.remainingToday, 3);
    await prefs.setString(RewardedAdLimiter.dateKey, '2026-12-31');
    await prefs.setInt(RewardedAdLimiter.countKey, 3);
    expect(limiter.remainingToday, 3);
  });

  test('既存の保存キーには書かない', () async {
    final before = prefs.getKeys().toSet();
    await flow().run();
    expect(prefs.getKeys().difference(before), {
      RewardedAdLimiter.dateKey,
      RewardedAdLimiter.countKey,
    });
  });

  group('表示の文言', () {
    test('結果ごとのメッセージ', () {
      expect(
        rewardFlowMessage(
          const RewardFlowResult(RewardFlowStatus.granted, 'ninjin'),
        ),
        contains('にんじん'),
      );
      expect(
        rewardFlowMessage(
          const RewardFlowResult(RewardFlowStatus.limitReached),
        ),
        contains('1日3回'),
      );
      expect(
        rewardFlowMessage(const RewardFlowResult(RewardFlowStatus.cancelled)),
        contains('回数は減っていません'),
      );
      expect(
        rewardFlowMessage(const RewardFlowResult(RewardFlowStatus.failed)),
        contains('回数は減っていません'),
      );
      expect(
        rewardFlowMessage(const RewardFlowResult(RewardFlowStatus.busy)),
        isNull,
      );
    });

    test('もらえるのはふつうの食材なので「特別フード」とは書かない', () {
      for (final s in RewardFlowStatus.values) {
        final m = rewardFlowMessage(RewardFlowResult(s, 'kinomi'));
        expect(m ?? '', isNot(contains('特別')));
      }
    });

    testWidgets('ボタン：残り回数を表示し、上限では「おしまい」', (tester) async {
      Future<void> pump(int remaining) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: RewardedAdButton(remaining: remaining, onPressed: () {}),
            ),
          ),
        ),
      );
      await pump(3);
      expect(find.text('🎬 動画を見て食材をもらう（あと3回）'), findsOneWidget);
      expect(find.textContaining('特別'), findsNothing);
      await pump(0);
      expect(find.text('きょうの動画はおしまい（またあしたね）'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
