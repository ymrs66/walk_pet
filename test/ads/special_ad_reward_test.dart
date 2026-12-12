// Phase 4k：動画で特殊アイテムをもらう（報告書 96）。開発用データ＋テスト広告だけ。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/db/dev_sandbox.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/items/special_items.dart';
import 'package:walk_pet/domain/services/ad_policy.dart';
import 'package:walk_pet/domain/services/ad_reward_controller.dart';
import 'package:walk_pet/domain/services/rewarded_ad_limiter.dart';
import 'package:walk_pet/domain/services/rewarded_reward_flow.dart';
import 'package:walk_pet/presentation/providers/ad_providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/items/special_items_view.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

class _Shower implements RewardedShower {
  RewardedAdOutcome outcome = RewardedAdOutcome.earned;
  VoidCallback? late;
  int shows = 0;
  @override
  void loadRewarded() {}
  @override
  void discardRewarded() {}
  @override
  Future<RewardedAdOutcome> showRewarded({
    VoidCallback? onLateReward,
    VoidCallback? onShowed,
    VoidCallback? onDismissed,
    VoidCallback? onFailed,
  }) async {
    shows++;
    late = onLateReward;
    onShowed?.call();
    onDismissed?.call();
    return outcome;
  }
}

void main() {
  late DbGameStore store;
  late _Shower shower;

  AdRewardController controller({bool allowed = true}) => AdRewardController(
    store: store,
    gate: FullScreenAdGate(),
    shower: shower,
    remaining: () =>
        RewardedAdLimiter.dailyLimit - store.snapshot.adRewardsToday,
    specialItemsAllowed: () => allowed,
  );

  /// [dev]：開発用データとして開く
  Future<void> open({required bool dev}) async {
    final clock = FakeClock(DateTime(2026, 12, 11, 9))..install();
    addTearDown(clock.uninstall);
    final loc = await tempLocations();
    final first = await createDbContainer(
      prefs: await preparePrefs({}),
      health: FakeHealthRepository(steps: 0),
      locations: loc,
    );
    await closeDbContainer(first);
    final db = await GameDatabase.open(testDbFactory, loc);
    addTearDown(db.close);
    store = await DbGameStore.open(db, devData: dev);
    shower = _Shower();
  }

  test('選べるのは 3 種類（指示どおり）。どれも本当にある', () {
    expect(RewardedRewardFlow.specialItems, [
      'boost_shoes',
      'friendship_berry',
      'souvenir_bag',
    ]);
    for (final id in RewardedRewardFlow.specialItems) {
      expect(SpecialItems.byId(id), isNotNull);
    }
  });

  test('選んだ物を 1 つ渡す（食材には入らない）。食材の動画と合わせて 1 日 3 回', () async {
    await open(dev: true);
    final c = controller();
    final foods = store.snapshot.inventory.fold(0, (n, i) => n + i.count);
    final r = await c.watch('special_items', specialItemId: 'boost_shoes');
    expect(r.status, RewardFlowStatus.granted);
    expect(r.specialItemId, 'boost_shoes');
    expect(r.foodId, isNull);
    expect(store.snapshot.specialItems['boost_shoes'], 1);
    expect(store.snapshot.inventory.fold(0, (n, i) => n + i.count), foods);
    expect((await c.watch('home')).foodId, isNotNull, reason: '食材はこれまでどおり');
    expect(
      (await c.watch('special_items', specialItemId: 'souvenir_bag')).status,
      RewardFlowStatus.granted,
    );
    expect(store.snapshot.adRewardsToday, 3);
    for (final id in [null, 'friendship_berry']) {
      expect(
        (await c.watch('special_items', specialItemId: id)).status,
        RewardFlowStatus.limitReached,
      );
    }
    expect(shower.shows, 3, reason: '上限のあとは広告を出さない');
  });

  test('途中で閉じたら渡さない。後から届いた報酬は、その視聴で選んだ物を 1 回だけ', () async {
    await open(dev: true);
    final c = controller();
    final late = <RewardFlowResult>[];
    c.onLateResult = late.add;
    shower.outcome = RewardedAdOutcome.closedWithoutReward;
    expect(
      (await c.watch('special_items', specialItemId: 'souvenir_bag')).status,
      RewardFlowStatus.cancelled,
    );
    expect(store.snapshot.adRewardsToday, 0);
    expect(store.snapshot.specialItems, isEmpty);
    final first = shower.late!;
    // 次に食材の動画を見る
    shower.outcome = RewardedAdOutcome.earned;
    expect((await c.watch('home')).status, RewardFlowStatus.granted);
    first();
    first();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(late.map((r) => r.status), [
      RewardFlowStatus.granted,
      RewardFlowStatus.alreadyGranted,
    ]);
    expect(late.first.specialItemId, 'souvenir_bag');
    expect(store.snapshot.specialItems['souvenir_bag'], 1);
  });

  test('使ってよい場面でなければ、広告を表示する前に止める（見たのにもらえない、をなくす）', () async {
    await open(dev: true);
    final r = await controller(
      allowed: false,
    ).watch('special_items', specialItemId: 'boost_shoes');
    expect(r.status, RewardFlowStatus.failed);
    expect(
      (await controller().watch('x', specialItemId: 'dream_bell')).status,
      RewardFlowStatus.failed,
      reason: '一覧にない物',
    );
    expect(shower.shows, 0);
  });

  test('ふだんのデータには、データ層でも入らない', () async {
    await open(dev: false);
    await expectLater(
      store.grantAdReward(sessionId: 's', foodId: 'boost_shoes'),
      throwsStateError,
    );
    expect(store.snapshot.specialItems, isEmpty);
    expect(store.snapshot.adRewardsToday, 0);
    expect(
      await store.grantAdReward(sessionId: 's', foodId: 'kinomi'),
      isNotNull,
    );
  });

  test('使えるのは開発用データのときだけ', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(specialAdRewardsEnabledProvider), isFalse);
    DevSandbox.active.value = true;
    addTearDown(() => DevSandbox.active.value = false);
    c.invalidate(specialAdRewardsEnabledProvider);
    expect(c.read(specialAdRewardsEnabledProvider), isTrue);
  });

  testWidgets('見る前に、もらえる物・効果・残り・キャンセル・動画を見る を出す。ふだんは出さない', (tester) async {
    final prefs = await preparePrefs({});
    Future<void> pump(bool enabled) => tester.pumpWidget(
      ProviderScope(
        key: ValueKey(enabled),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          specialAdRewardsEnabledProvider.overrideWithValue(enabled),
          specialItemsProvider.overrideWithValue(const {}),
          boostsProvider.overrideWithValue(const []),
          adRewardsRemainingProvider.overrideWithValue(2),
        ],
        child: const MaterialApp(home: Scaffold(body: SpecialItemsView())),
      ),
    );
    await pump(false);
    expect(find.byKey(const Key('special-ad-card')), findsNothing);
    await pump(true);
    await tester.tap(find.byKey(const Key('special-ad-boost_shoes')));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    for (final t in ['てくてくシューズ', '3,000歩', 'きょうの残り：2回', 'キャンセル', '動画を見る']) {
      expect(
        find.descendant(of: dialog, matching: find.textContaining(t)),
        findsWidgets,
        reason: t,
      );
    }
    await tester.tap(find.byKey(const Key('rewarded-cancel')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
