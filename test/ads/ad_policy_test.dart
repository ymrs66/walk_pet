import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/core/config/ad_config.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/legacy_game_store.dart';
import 'package:walk_pet/domain/services/ad_policy.dart';
import 'package:walk_pet/domain/services/ad_reward_controller.dart';
import 'package:walk_pet/domain/services/ad_service.dart';
import 'package:walk_pet/domain/services/ads_bootstrap_service.dart';
import 'package:walk_pet/domain/services/eu_region.dart';
import 'package:walk_pet/domain/services/interstitial_ad_manager.dart';
import 'package:walk_pet/domain/services/interstitial_controller.dart';
import 'package:walk_pet/domain/services/rewarded_ad_limiter.dart';
import 'package:walk_pet/domain/services/rewarded_reward_flow.dart';
import 'package:walk_pet/presentation/providers/ad_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/inventory_screen.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

/// Phase 1b-Ads：広告の表示の条件・頻度・履歴・同意・リワードの共有
void main() {
  late FakeClock clock;
  final day0 = DateTime(2026, 12, 10, 9);

  setUp(() {
    clock = FakeClock(day0)..install();
    addTearDown(clock.uninstall);
  });

  group('AdPolicy（インタースティシャルの判定）', () {
    const policy = AdPolicy();
    late DateTime now;
    setUp(() => now = DateTime(2026, 12, 12, 12));

    AdUsage usage({
      String firstUse = '2026-12-10',
      int opens = 5,
      Duration session = const Duration(minutes: 2),
      int actions = 3,
      Duration play = const Duration(minutes: 5),
      DateTime? resumedAt,
    }) => AdUsage(
      firstUseDate: firstUse,
      openCount: opens,
      sessionStart: now.subtract(session),
      actionsToday: actions,
      playToday: play,
      resumedAt: resumedAt,
    );

    AdBlock? check({
      AdUsage? u,
      AdHistoryStats h = const AdHistoryStats(),
      bool fullScreenBusy = false,
      bool screenBusy = false,
      bool loaded = true,
    }) => policy.checkInterstitial(
      now: now,
      usage: u ?? usage(),
      history: h,
      fullScreenBusy: fullScreenBusy,
      screenBusy: screenBusy,
      loaded: loaded,
    );

    test('条件をすべて満たせば出す', () => expect(check(), isNull));

    test('初めて使った日は出さない', () {
      expect(check(u: usage(firstUse: '2026-12-12')), AdBlock.firstUseDay);
    });

    test('開いた回数 2 回 → 出さない、3 回 → 出す', () {
      expect(check(u: usage(opens: 2)), AdBlock.fewOpens);
      expect(check(u: usage(opens: 3)), isNull);
    });

    test('今回の利用 59 秒 → 出さない、60 秒 → 出す', () {
      expect(
        check(u: usage(session: const Duration(seconds: 59))),
        AdBlock.shortSession,
      );
      expect(check(u: usage(session: const Duration(seconds: 60))), isNull);
    });

    test('対象の操作 2 回 → 出さない、3 回 → 出す', () {
      expect(check(u: usage(actions: 2)), AdBlock.fewActions);
      expect(check(u: usage(actions: 3)), isNull);
    });

    test('アプリに戻った直後は出さない', () {
      expect(
        check(u: usage(resumedAt: now.subtract(const Duration(seconds: 3)))),
        AdBlock.justResumed,
      );
      expect(
        check(u: usage(resumedAt: now.subtract(const Duration(seconds: 10)))),
        isNull,
      );
    });

    test('前回の全画面広告から 4 分 59 秒 → 出さない、5 分 → 出す', () {
      expect(
        check(
          h: AdHistoryStats(
            lastFullScreenAt: now.subtract(
              const Duration(minutes: 4, seconds: 59),
            ),
          ),
        ),
        AdBlock.interval,
      );
      expect(
        check(
          h: AdHistoryStats(
            lastFullScreenAt: now.subtract(const Duration(minutes: 5)),
          ),
        ),
        isNull,
      );
    });

    test('1 回目：今日の操作時間 4 分 59 秒 → 出さない、5 分 → 出す', () {
      expect(
        check(u: usage(play: const Duration(minutes: 4, seconds: 59))),
        AdBlock.shortPlay,
      );
      expect(check(u: usage(play: const Duration(minutes: 5))), isNull);
    });

    test('2 回目：操作時間 20 分以上 ＋ 前回から 30 分以上の両方がいる。3 回目はない', () {
      AdBlock? second(Duration play, Duration since, {int shown = 1}) {
        final at = now.subtract(since);
        return check(
          u: usage(play: play),
          h: AdHistoryStats(
            interstitialsToday: shown,
            lastFullScreenAt: at,
            lastInterstitialAt: at,
          ),
        );
      }

      const m = Duration(minutes: 1);
      expect(second(m * 19, m * 40), AdBlock.shortPlay);
      expect(second(m * 40, m * 29), AdBlock.interval);
      expect(second(m * 20, m * 30), isNull);
      expect(second(m * 300, m * 300, shown: 2), AdBlock.dailyLimit);
      // 日付をまたいでも、前の日のインタースティシャルから 30 分は空ける
      expect(second(m * 10, m * 29, shown: 0), AdBlock.interval);
    });

    test('時刻が前回の表示より前（時刻を戻した）→ 出さない', () {
      expect(
        check(
          h: AdHistoryStats(
            lastFullScreenAt: now.add(const Duration(hours: 1)),
          ),
        ),
        AdBlock.clockRolledBack,
      );
    });

    test('他の全画面広告の表示中・ダイアログや演出の途中・読み込み前 → 出さない', () {
      expect(check(fullScreenBusy: true), AdBlock.otherFullScreenAd);
      expect(check(screenBusy: true), AdBlock.busyScreen);
      expect(check(loaded: false), AdBlock.notLoaded);
    });

    test('数値は AdPolicyConfig の 1 か所で変えられる', () {
      const custom = AdPolicy(
        AdPolicyConfig(minActions: 1, minInterval: Duration(minutes: 3)),
      );
      expect(
        custom.checkInterstitial(
          now: now,
          usage: usage(actions: 1),
          history: AdHistoryStats(
            lastFullScreenAt: now.subtract(const Duration(minutes: 3)),
          ),
          fullScreenBusy: false,
          screenBusy: false,
          loaded: true,
        ),
        isNull,
      );
      expect(RewardedAdLimiter.dailyLimit, AdPolicyConfig.rewardedDailyLimit);
    });
  });

  group('AdUsageTracker（使い方を数える）', () {
    test('インストールした日・開いた回数・30 分以上離れたら数え直す', () async {
      final prefs = await preparePrefs();
      final t = AdUsageTracker(prefs);
      await t.onLaunch();
      expect(t.usage.firstUseDate, '2026-12-10');
      expect(t.usage.openCount, 1);
      clock.advance(const Duration(minutes: 2));
      t.onPaused();
      clock.advance(const Duration(minutes: 10));
      await t.onResumed();
      expect(t.usage.openCount, 1, reason: '短い離脱は同じ利用');
      expect(
        clock.now.difference(t.usage.sessionStart),
        const Duration(minutes: 2),
        reason: '離れていた時間は今回の利用に含めない',
      );
      t.onPaused();
      clock.advance(const Duration(minutes: 30));
      await t.onResumed();
      expect(t.usage.openCount, 2);
      expect(t.usage.sessionStart, clock.now);
      expect(t.usage.resumedAt, clock.now);
      // 再起動しても初めて使った日・回数は残る
      final again = AdUsageTracker(prefs);
      await again.onLaunch();
      expect(again.usage.firstUseDate, '2026-12-10');
      expect(again.usage.openCount, 3);
    });

    test('対象の操作はその日の中で持ち越し、表示したら 0、日付が変わると 0', () async {
      final prefs = await preparePrefs();
      final t = AdUsageTracker(prefs);
      await t.recordAction();
      await t.recordAction();
      expect(t.usage.actionsToday, 2);
      await t.resetActions();
      expect(t.usage.actionsToday, 0);
      await t.recordAction();
      clock.nextDay();
      expect(t.usage.actionsToday, 0);
      await t.recordAction();
      expect(t.usage.actionsToday, 1);
    });
  });

  group('操作時間（画面に触れている間の、その日の合計）', () {
    late SharedPreferences prefs;
    late AdUsageTracker t;
    setUp(() async {
      prefs = await preparePrefs();
      t = AdUsageTracker(prefs);
    });
    void play(int sec, {int every = 10}) {
      t.touch();
      for (var i = 0; i < sec ~/ every; i++) {
        clock.advance(Duration(seconds: every));
        t.touch();
      }
    }

    test('触れている間を足す。置いたままは 60 秒まで。再起動しても続く', () {
      play(120);
      expect(t.usage.playToday, const Duration(minutes: 2));
      clock.advance(const Duration(minutes: 25));
      t.touch();
      expect(t.usage.playToday, const Duration(minutes: 3));
      expect(
        AdUsageTracker(prefs).usage.playToday,
        const Duration(minutes: 3),
      );
    });

    test('アプリを離れている間・広告の間は足さない。日付が変わると 0', () async {
      play(60);
      t.onPaused();
      clock.advance(const Duration(minutes: 5));
      await t.onResumed();
      play(60);
      expect(t.usage.playToday, const Duration(minutes: 2));
      final c = await _adContainer(prefs);
      final tracker = c.read(adUsageTrackerProvider);
      tracker.touch();
      c.read(fullScreenAdGateProvider).tryAcquire();
      clock.advance(const Duration(seconds: 30));
      c.read(fullScreenAdGateProvider).release();
      tracker.touch();
      expect(tracker.usage.playToday, const Duration(minutes: 2));
      clock.nextDay();
      expect(tracker.usage.playToday, Duration.zero);
      tracker.touch();
      expect(tracker.usage.playToday, Duration.zero);
    });

    test('連打しても、時間は実際にたった分だけ', () {
      for (var i = 0; i < 500; i++) {
        t.touch();
      }
      expect(t.usage.playToday, Duration.zero);
    });

    test('時刻を戻しても減らない・増えない', () {
      play(60);
      clock.setTo(clock.now.subtract(const Duration(minutes: 30)));
      t.touch();
      expect(t.usage.playToday, const Duration(minutes: 1));
    });
  });

  test('FullScreenAdGate：表示中にもう 1 つは断る', () {
    final g = FullScreenAdGate();
    expect(g.tryAcquire(), isTrue);
    expect(g.tryAcquire(), isFalse);
    g.release();
    expect(g.tryAcquire(), isTrue);
  });

  group('インタースティシャル（SQLite の履歴）', () {
    late StorageLocations loc;
    late SharedPreferences prefs;
    late ProviderContainer c;
    late FakeInterstitial ad;
    late FullScreenAdGate gate;

    Future<void> openApp() async {
      c = await createDbContainer(
        prefs: prefs,
        health: FakeHealthRepository(),
        locations: loc,
      );
    }

    /// その日の操作時間を置く（数え方は別のテストで確かめる）
    Future<void> setPlay(Duration d) async {
      await prefs.setString('ad_play_date', AdPolicy.dateString(clock.now));
      await prefs.setInt('ad_play_ms', d.inMilliseconds);
    }

    InterstitialController controller() => InterstitialController(
      store: c.read(gameStoreProvider),
      tracker: tracker,
      gate: gate,
      shower: ad,
    );

    setUp(() async {
      loc = await tempLocations();
      // インストールは 2 日前。3 回目の起動
      prefs = await preparePrefs({
        'ad_first_use_date': '2026-12-08',
        'ad_open_count': 2,
      });
      ad = FakeInterstitial();
      gate = FullScreenAdGate();
      await openApp();
      tracker = AdUsageTracker(prefs);
      await tracker.onLaunch();
      clock.advance(const Duration(minutes: 2));
      await setPlay(const Duration(hours: 1));
      for (var i = 0; i < 3; i++) {
        await tracker.recordAction();
      }
    });

    Future<void> act3() async {
      for (var i = 0; i < 3; i++) {
        await tracker.recordAction();
      }
    }

    test('条件を満たせば出し、表示・閉じたを記録。操作の回数は 0 に戻る', () async {
      expect(
        await controller().maybeShow(placement: 'inventory_to_home'),
        isNull,
      );
      expect(ad.shows, 1);
      final stats = await c.read(gameStoreProvider).adHistoryStats();
      expect(stats.interstitialsToday, 1);
      expect(stats.lastFullScreenAt, clock.now);
      expect(tracker.usage.actionsToday, 0);
    });

    test('30 分の間隔・1 日 2 回。再起動しても回数と時刻は残る。日付が変わると戻る', () async {
      final ctl = controller();
      expect(await ctl.maybeShow(placement: 'p'), isNull);
      await act3();
      clock.advance(const Duration(minutes: 29));
      expect(await ctl.maybeShow(placement: 'p'), AdBlock.interval);
      clock.advance(const Duration(minutes: 1));
      await setPlay(const Duration(minutes: 19));
      expect(await ctl.maybeShow(placement: 'p'), AdBlock.shortPlay);
      await setPlay(const Duration(minutes: 20));
      expect(await ctl.maybeShow(placement: 'p'), isNull);
      await act3();
      clock.advance(const Duration(minutes: 30));
      // 再起動
      await closeDbContainer(c);
      await openApp();
      expect(await controller().maybeShow(placement: 'p'), AdBlock.dailyLimit);
      expect(ad.shows, 2);
      clock.setTo(DateTime(2026, 12, 11, 9));
      final t2 = AdUsageTracker(prefs);
      await t2.onLaunch();
      clock.advance(const Duration(minutes: 2));
      for (var i = 0; i < 3; i++) {
        await t2.recordAction();
      }
      tracker = t2;
      expect(await controller().maybeShow(placement: 'p'), AdBlock.shortPlay);
      await setPlay(const Duration(minutes: 5));
      expect(await controller().maybeShow(placement: 'p'), isNull);
    });

    test('リワードを閉じてから 5 分は出さない', () async {
      final store = c.read(gameStoreProvider);
      await store.recordAdEvent(
        sessionId: 'r1',
        format: 'rewarded',
        placement: 'home',
        event: 'shown',
      );
      clock.advance(const Duration(seconds: 30));
      await store.recordAdEvent(
        sessionId: 'r1',
        format: 'rewarded',
        placement: 'home',
        event: 'dismissed',
      );
      clock.advance(const Duration(minutes: 4));
      expect(await controller().maybeShow(placement: 'p'), AdBlock.interval);
      clock.advance(const Duration(minutes: 1));
      expect(await controller().maybeShow(placement: 'p'), isNull);
    });

    test('時刻を戻した：今の時刻に置き直し、そこから 30 分は出さない', () async {
      expect(await controller().maybeShow(placement: 'p'), isNull);
      await act3();
      clock.setTo(clock.now.subtract(const Duration(hours: 3)));
      expect(
        await controller().maybeShow(placement: 'p'),
        AdBlock.clockRolledBack,
      );
      clock.advance(const Duration(minutes: 4));
      expect(await controller().maybeShow(placement: 'p'), AdBlock.interval);
      clock.advance(const Duration(minutes: 26));
      expect(await controller().maybeShow(placement: 'p'), isNull);
    });

    test('表示に失敗した・読み込まれていない → 回数・間隔に数えない', () async {
      ad.result = FullScreenShowResult.failed;
      expect(await controller().maybeShow(placement: 'p'), AdBlock.notLoaded);
      ad.ready = false;
      expect(await controller().maybeShow(placement: 'p'), AdBlock.notLoaded);
      final stats = await c.read(gameStoreProvider).adHistoryStats();
      expect(stats.interstitialsToday, 0);
      expect(stats.lastFullScreenAt, isNull);
      expect(gate.busy, isFalse);
    });

    test('表示中にもう 1 つ要求 → 断る（多重表示の防止）', () async {
      final pending = Completer<FullScreenShowResult>();
      ad.pending = pending;
      final first = controller().maybeShow(placement: 'p');
      await Future<void>.delayed(Duration.zero);
      expect(
        await controller().maybeShow(placement: 'p'),
        AdBlock.otherFullScreenAd,
      );
      pending.complete(FullScreenShowResult.dismissed);
      expect(await first, isNull);
    });

    test('画面の切り替えの後、アプリが前面にない → 遅れて突然出さない', () async {
      expect(
        await controller().maybeShow(placement: 'p', canStillShow: () => false),
        AdBlock.tooLate,
      );
      expect(ad.shows, 0);
      expect(gate.busy, isFalse);
      expect(await controller().maybeShow(placement: 'p'), isNull);
    });

    test('データを初期化しても 1 日の回数は戻らない', () async {
      final ctl = controller();
      for (var i = 0; i < 2; i++) {
        expect(await ctl.maybeShow(placement: 'p'), isNull);
        await act3();
        clock.advance(const Duration(minutes: 30));
      }
      await c.read(gameActionsProvider).resetAllData();
      expect(await controller().maybeShow(placement: 'p'), AdBlock.dailyLimit);
    });

    test('広告を使わない（本番 ID が未設定）・旧データのモード → 出さない', () async {
      final none = InterstitialController(
        store: c.read(gameStoreProvider),
        tracker: tracker,
        gate: gate,
        shower: null,
      );
      expect(await none.maybeShow(placement: 'p'), AdBlock.disabled);
      final legacy = InterstitialController(
        store: LegacyGameStore(
          LocalDatasource(prefs),
          RewardedAdLimiter(prefs),
        ),
        tracker: tracker,
        gate: gate,
        shower: ad,
      );
      expect(await legacy.maybeShow(placement: 'p'), AdBlock.disabled);
      expect(ad.shows, 0);
    });
  });

  group('リワード（ホームともちもので共有）', () {
    late ProviderContainer c;
    late FakeRewarded rewarded;

    setUp(() async {
      final loc = await tempLocations();
      final prefs = await preparePrefs();
      rewarded = FakeRewarded();
      c = await createDbContainer(
        prefs: prefs,
        health: FakeHealthRepository(),
        locations: loc,
        overrides: [rewardedShowerProvider.overrideWithValue(rewarded)],
      );
    });

    AdRewardController ctl() => c.read(adRewardControllerProvider);
    Future<List<Map<String, Object?>>> events() =>
        (c.read(gameStoreProvider) as DbGameStore).db.reader.query(
          'ad_events',
          orderBy: 'id',
        );

    test('1 日 3 回をホームともちもので共有し、表示・閉じた・報酬を記録', () async {
      expect((await ctl().watch('home')).status, RewardFlowStatus.granted);
      expect((await ctl().watch('inventory')).status, RewardFlowStatus.granted);
      expect(c.read(adRewardsRemainingProvider), 1);
      expect((await ctl().watch('home')).status, RewardFlowStatus.granted);
      expect(
        (await ctl().watch('inventory')).status,
        RewardFlowStatus.limitReached,
      );
      final e = await events();
      expect(
        e.where((r) => r['event'] == 'rewarded').map((r) => r['placement']),
        ['home', 'inventory', 'home'],
      );
      expect(e.where((r) => r['event'] == 'shown').length, 3);
      expect(e.where((r) => r['event'] == 'dismissed').length, 3);
    });

    test('途中で閉じた → 渡さない・回数も減らない。後から届いた報酬はその視聴の ID で 1 回だけ', () async {
      final late = <RewardFlowResult>[];
      ctl().onLateResult = late.add;
      rewarded.outcome = RewardedAdOutcome.closedWithoutReward;
      expect((await ctl().watch('home')).status, RewardFlowStatus.cancelled);
      expect(c.read(adRewardsRemainingProvider), 3);
      final firstLate = rewarded.lastLateReward!;
      // 次の視聴（最後の視聴が変わる）
      rewarded.outcome = RewardedAdOutcome.earned;
      expect((await ctl().watch('inventory')).status, RewardFlowStatus.granted);
      // 1 回目の広告の報酬が遅れて 2 回届いた → 1 回目の視聴として 1 回だけ
      firstLate();
      firstLate();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(late.map((r) => r.status), [
        RewardFlowStatus.granted,
        RewardFlowStatus.alreadyGranted,
      ]);
      expect(c.read(adRewardsRemainingProvider), 1);
      final ids = (await events())
          .where((r) => r['event'] == 'rewarded')
          .map((r) => r['session_id'])
          .toSet();
      expect(ids.length, 2, reason: '別の視聴の報酬と混同しない');
    });

    test('視聴中に日付が変わった：見始めた日の 1 回として数える（翌日の回数は減らない）', () async {
      clock.setTo(DateTime(2026, 12, 10, 23, 59, 50));
      rewarded.onShow = () => clock.setTo(DateTime(2026, 12, 11, 0, 0, 20));
      expect((await ctl().watch('home')).status, RewardFlowStatus.granted);
      await c.read(gameStoreProvider).reload();
      expect(c.read(adRewardsRemainingProvider), 3, reason: '12/11 は 3 回');
    });

    test('全画面広告の表示中は見られない（準備中として扱い、回数は減らない）', () async {
      final gate = c.read(fullScreenAdGateProvider);
      gate.tryAcquire();
      expect((await ctl().watch('home')).status, RewardFlowStatus.notReady);
      gate.release();
      expect(c.read(adRewardsRemainingProvider), 3);
    });

    test('準備できていない → 読み込み直しを頼む。全画面の枠は空ける', () async {
      rewarded.outcome = RewardedAdOutcome.notReady;
      expect((await ctl().watch('home')).status, RewardFlowStatus.notReady);
      expect(rewarded.loads, 1);
      expect(c.read(fullScreenAdGateProvider).busy, isFalse);
    });
  });

  group('同意（UMP）と SDK の初期化の順番', () {
    setUp(preparePrefs);
    test('同意 → 確認 → ATT → 初期化。同意を取れなければ広告を要求しない（ゲームは続く）', () async {
      final log = <String>[];
      final ok = FakeConsent(can: true, log: log);
      expect(
        await AdsBootstrapService.prepare(
          consent: ok,
          beforeInit: () async => log.add('att'),
          initSdk: () async => log.add('init'),
        ),
        isTrue,
      );
      expect(log, ['gather', 'can', 'att', 'init']);

      log.clear();
      final ng = FakeConsent(can: false, log: log, gatherFails: true);
      expect(
        await AdsBootstrapService.prepare(
          consent: ng,
          initSdk: () async => log.add('init'),
        ),
        isFalse,
      );
      expect(log, ['gather', 'can']);
    });

    test('ATT の拒否・失敗では広告と機能を変えない。初期化の失敗では要求しない', () async {
      final consent = FakeConsent(can: true, log: []);
      expect(
        await AdsBootstrapService.prepare(
          consent: consent,
          beforeInit: () async => throw Exception('denied'),
          initSdk: () async {},
        ),
        isTrue,
      );
      expect(
        await AdsBootstrapService.prepare(
          consent: consent,
          initSdk: () async => throw Exception('init'),
        ),
        isFalse,
      );
    });

    group('同意の状態を確かめられなければ、地域に関係なく広告を要求しない', () {
      setUp(() async {
        await preparePrefs();
        AdsBootstrapService.debugReset();
      });
      tearDown(AdsBootstrapService.debugReset);

      test('判定の表（canRequestAds が true でも、それだけでは決めない）', () {
        const ok = ConsentUpdate.ok, off = ConsentUpdate.offline;
        const bad = ConsentUpdate.misconfigured;
        const obtained = ConsentStatus.obtained;
        const none = ConsentStatus.notRequired;
        final cases = <(ConsentUpdate, ConsentStatus, String?, bool, bool)>[
          // 更新, 状態, 前に確かめた状態, 欧州かも, 要求するか
          (ok, obtained, null, true, true),
          (ok, obtained, null, false, true),
          (ok, none, null, false, true),
          (ok, none, null, true, true), // UMP の正常な判定を優先する
          (ok, ConsentStatus.required, null, true, false),
          (ok, ConsentStatus.required, 'obtained', false, false), // 期限切れなど
          (ok, ConsentStatus.unknown, null, false, false),
          // 設定の不備：日本でも、前の状態があっても、要求しない
          for (final s in ConsentStatus.values)
            for (final eu in [true, false]) (bad, s, s.name, eu, false),
          // 通信の失敗・時間切れ
          (off, ConsentStatus.unknown, null, false, false), // はじめての起動
          (off, none, null, false, false),
          (off, obtained, 'obtained', true, true),
          (off, obtained, 'obtained', false, true),
          (off, none, 'notRequired', false, true),
          (off, none, 'notRequired', true, false), // 欧州へ移動したかもしれない
          (off, none, 'obtained', false, false), // 食いちがい
          (off, ConsentStatus.required, 'obtained', false, false),
        ];
        for (final (update, status, previous, eu, want) in cases) {
          for (final can in [true, false]) {
            expect(
              AdsBootstrapService.decide(
                canRequestAds: can,
                update: update,
                status: status,
                previous: previous,
                maybeEurope: eu,
              ),
              can && want,
              reason: '$update $status 前=$previous 欧州=$eu can=$can',
            );
          }
        }
      });

      test('エラーの番号：通信の失敗と分かる物だけ offline。ほかは設定の不備として扱う', () {
        ConsentUpdate android(int c) => UmpAdConsent.updateError(c, isIOS: false);
        ConsentUpdate ios(int c) => UmpAdConsent.updateError(c, isIOS: true);
        expect([2, 4].map(android).toSet(), {ConsentUpdate.offline});
        expect(
          [0, 1, 3, 5, 99].map(android).toSet(),
          {ConsentUpdate.misconfigured},
        );
        expect(ios(3), ConsentUpdate.offline);
        expect(
          [0, 1, 2, 4, 99].map(ios).toSet(),
          {ConsentUpdate.misconfigured},
        );
      });

      test('次の起動：成功 → 通信の失敗では前の状態を使う。設定の不備がはさまると使わない', () async {
        AdsBootstrapService.looksEuropean = () => false;
        Future<bool> launch(ConsentUpdate u) => AdsBootstrapService.prepare(
          consent: FakeConsent(can: true, log: [], update: u),
          initSdk: () async {},
        );
        expect(await launch(ConsentUpdate.offline), isFalse);
        expect(await launch(ConsentUpdate.ok), isTrue);
        expect(await launch(ConsentUpdate.offline), isTrue);
        expect(await launch(ConsentUpdate.misconfigured), isFalse);
        expect(await launch(ConsentUpdate.offline), isFalse);
      });

      test('要求しないときは、ATT も SDK の初期化もしない', () async {
        final log = <String>[];
        await AdsBootstrapService.prepare(
          consent: FakeConsent(
            can: true,
            log: [],
            update: ConsentUpdate.misconfigured,
          ),
          beforeInit: () async => log.add('att'),
          initSdk: () async => log.add('init'),
        );
        expect(log, isEmpty);
      });

      test('設定の「プライバシー設定」を閉じた後も、同じ判定を通る', () async {
        AdsBootstrapService.consent = FakeConsent(
          can: true,
          log: [],
          update: ConsentUpdate.misconfigured,
        );
        await AdsBootstrapService.debugPrepare();
        expect(await AdsBootstrapService.showPrivacyOptions(), isFalse);
        expect(AdsBootstrapService.adsAllowed.value, isFalse);
      });

      test('バナー・動画・全画面広告：SDK に広告を頼む場所は 3 つだけで、どれも判定を通る', () {
        final calls = <String>[];
        for (final f in Directory('lib').listSync(recursive: true)) {
          if (f is! File || !f.path.endsWith('.dart')) continue;
          final s = f.readAsStringSync();
          if (RegExp(r'RewardedAd\.load\(|InterstitialAd\.load\(|\bBannerAd\(|AppOpenAd|NativeAd\(')
              .hasMatch(s)) {
            calls.add(f.uri.pathSegments.last);
          }
        }
        expect(calls.toSet(), {
          'ad_service.dart',
          'interstitial_ad_manager.dart',
          'anchored_banner_ad.dart',
        });
        // 判定が false のとき、読み込みは SDK を呼ばずに戻る（呼べば例外になる）
        AdsBootstrapService.debugReset();
        AdService().loadRewarded();
        InterstitialAdManager('x').load();
      });

      test('使っている間に欧州へ移動：答えていなければ止める。日本のままなら止めない', () async {
        final consent = FakeConsent(can: true, log: []);
        AdsBootstrapService.consent = consent;
        AdsBootstrapService.looksEuropean = () => false;
        await AdsBootstrapService.debugPrepare();
        expect(AdsBootstrapService.adsAllowed.value, isTrue);
        expect(await AdsBootstrapService.stopIfMovedToEurope(), isFalse);
        AdsBootstrapService.looksEuropean = () => true;
        consent.state = ConsentStatus.obtained;
        expect(await AdsBootstrapService.stopIfMovedToEurope(), isFalse);
        consent.state = ConsentStatus.notRequired; // 日本で確かめた結果
        expect(await AdsBootstrapService.stopIfMovedToEurope(), isTrue);
        expect(AdsBootstrapService.adsAllowed.value, isFalse);
        expect(AdsBootstrapService.isInitialized, isFalse);
      });

      test('端末の設定からの見分け方', () {
        bool m(String? c, int minutes) => EuRegion.maybe(
          country: c,
          utcOffset: Duration(minutes: minutes),
        );
        expect(EuRegion.countries.length, 32 + 7);
        expect(m('JP', 540), isFalse);
        expect(m('US', -300), isFalse);
        expect(m('IN', 330), isFalse);
        expect(m(null, 540), isFalse);
        expect(m('DE', 540), isTrue, reason: '欧州の人が日本に来た');
        expect(m('gb', 540), isTrue);
        for (final o in [-60, 0, 60, 120, 180]) {
          expect(m('JP', o), isTrue, reason: '日本の人が欧州へ行った');
        }
      });
    });

    testWidgets('同意の画面を 1 分以上読んでいても、途中で切らない', (tester) async {
      final consent = FakeConsent(
        can: true,
        log: [],
        reading: const Duration(minutes: 3),
      );
      bool? result;
      AdsBootstrapService.prepare(
        consent: consent,
        initSdk: () async {},
      ).then((v) => result = v);
      await tester.pump(const Duration(minutes: 2));
      expect(result, isNull);
      await tester.pump(const Duration(minutes: 2));
      expect(result, isTrue);
    });

    test('ATT：まだ答えていない人だけ。欧州で保存を断った人には重ねて聞かない', () {
      bool ask({bool undecided = true, int? gdpr, String? purposes}) =>
          AdsBootstrapService.shouldAskAtt(
            undecided: undecided,
            tcf: (gdprApplies: gdpr, purposes: purposes),
          );
      expect(ask(undecided: false, gdpr: 1, purposes: '1'), isFalse);
      expect(ask(), isTrue); // 日本など：記録なし
      expect(ask(gdpr: 0), isTrue);
      expect(ask(gdpr: 1, purposes: '10000000000'), isTrue);
      expect(ask(gdpr: 1, purposes: '01111111111'), isFalse);
      expect(ask(gdpr: 1, purposes: ''), isFalse);
      expect(ask(gdpr: 1), isFalse);
      expect(AdsBootstrapService.shouldAskAtt(undecided: true), isTrue);
    });

    test('同意の確認が返ってこない → 待ちすぎずに進む', () async {
      final consent = FakeConsent(can: false, log: [], hang: true);
      expect(
        await AdsBootstrapService.prepare(
          consent: consent,
          initSdk: () async {},
          timeout: const Duration(milliseconds: 10),
        ),
        isFalse,
      );
    });
  });

  test('同意を変えた後：読み込み済みの広告を捨て、要求してよいときだけ読み直す', () {
    final r = FakeRewarded();
    refreshAdsAfterConsentChange(r, null, false);
    expect((r.discards, r.loads), (1, 0));
    refreshAdsAfterConsentChange(r, null, true);
    expect((r.discards, r.loads), (2, 1));
  });

  group('健康データ・本番 ID', () {
    test('広告の要求に健康データ（キーワード・URL など）を入れない', () {
      expect(AdConfig.request.keywords, isNull);
      expect(AdConfig.request.contentUrl, isNull);
      expect(AdConfig.request.neighboringContentUrls, isNull);
      expect(AdConfig.request.extras, isNull);
      expect(AdConfig.maxAdContentRating, 'G');
    });

    test('本番 ID が未設定の形式は出さない。テストビルドは Google のテスト ID', () {
      expect(AdConfig.interstitialProductionId(''), isNull);
      expect(
        AdConfig.interstitialProductionId('ca-app-pub-1/2'),
        'ca-app-pub-1/2',
      );
      if (!kReleaseMode) {
        expect(
          AdConfig.interstitialAdUnitId,
          startsWith('ca-app-pub-3940256099942544/'),
        );
      }
    });
  });

  testWidgets('ホームの動画の案内：残り回数・もらえるもの・確率を出す', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HomeRewardedCard(remaining: 2, onPressed: () {})),
      ),
    );
    expect(find.textContaining('あと2回'), findsOneWidget);
    expect(find.textContaining('1/3'), findsOneWidget);
    expect(find.textContaining('きのみ'), findsOneWidget);
  });
}

late AdUsageTracker tracker;

class FakeInterstitial implements InterstitialShower {
  bool ready = true;
  int shows = 0;
  FullScreenShowResult result = FullScreenShowResult.dismissed;
  Completer<FullScreenShowResult>? pending;

  @override
  bool get isReady => ready;

  @override
  Future<FullScreenShowResult> show({required VoidCallback onShowed}) async {
    if (!ready) return FullScreenShowResult.notReady;
    if (result == FullScreenShowResult.dismissed) {
      shows++;
      onShowed();
    }
    final p = pending;
    if (p != null) {
      pending = null;
      return p.future;
    }
    return result;
  }
}

class FakeRewarded implements RewardedShower {
  RewardedAdOutcome outcome = RewardedAdOutcome.earned;
  int loads = 0;
  VoidCallback? lastLateReward;
  VoidCallback? onShow;

  int discards = 0;

  @override
  void loadRewarded() => loads++;

  @override
  void discardRewarded() => discards++;

  @override
  Future<RewardedAdOutcome> showRewarded({
    VoidCallback? onLateReward,
    VoidCallback? onShowed,
    VoidCallback? onDismissed,
    VoidCallback? onFailed,
  }) async {
    if (outcome == RewardedAdOutcome.notReady) return outcome;
    lastLateReward = onLateReward;
    onShowed?.call();
    await Future<void>.delayed(Duration.zero);
    onShow?.call();
    onDismissed?.call();
    return outcome;
  }
}

class FakeConsent implements AdConsent {
  FakeConsent({
    required this.can,
    required this.log,
    this.gatherFails = false,
    this.hang = false,
    this.reading = Duration.zero,
    this.state = ConsentStatus.notRequired,
    this.update = ConsentUpdate.ok,
  });

  ConsentStatus state;
  final ConsentUpdate update;

  @override
  Future<ConsentStatus> status() async => state;

  final bool can;
  final List<String> log;
  final bool gatherFails;
  final bool hang;
  final Duration reading;

  @override
  Future<ConsentUpdate> gather() async {
    log.add('gather');
    if (hang) await Completer<void>().future;
    if (reading > Duration.zero) await Future<void>.delayed(reading);
    if (gatherFails) throw Exception('form error');
    return update;
  }

  @override
  Future<bool> canRequestAds() async {
    log.add('can');
    return can;
  }

  @override
  Future<bool> privacyOptionsRequired() async => false;

  @override
  Future<void> showPrivacyOptions() async {}
}

Future<ProviderContainer> _adContainer(SharedPreferences prefs) async {
  final c = ProviderContainer(
    overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
  );
  addTearDown(c.dispose);
  return c;
}
