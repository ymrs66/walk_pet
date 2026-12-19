// Phase 6-5：前の版（DB 版 11）から「当日確認方式」への移行と、画面の表示（報告書121・122）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/app_startup.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/models/health_permission_status.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/data/store/legacy_game_store.dart';
import 'package:walk_pet/domain/help/help_topics.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/domain/services/walk_streak.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/records_screen.dart';
import 'package:walk_pet/presentation/screens/home_screen.dart';
import 'package:walk_pet/presentation/widgets/home/home_dialogs.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

/// 前の版から遊んでいる人（お知らせの対象）
class _OldPlayer extends LegacyGameStore {
  _OldPlayer(super.ds, super.limiter, {super.repository});

  @override
  Future<bool> playedBeforeDailyRule() async => true;
}

void main() {
  late FakeClock clock;
  late FakeHealthRepository health;
  late SharedPreferences prefs;

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 1, 9))..install();
    addTearDown(clock.uninstall);
    health = FakeHealthRepository(steps: 0);
    prefs = await preparePrefs();
  });

  group('11. 前の版（DB 版 11）からの移行', () {
    late StorageLocations loc;
    late ProviderContainer c;

    Future<void> open() async {
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
    GameSnapshot snap() => store().snapshot;
    Future<void> walk(int steps) async {
      health.setSuccess(steps);
      await c.read(gameActionsProvider).sync(SyncReason.launch);
    }

    Future<List<Map<String, Object?>>> rows(String table) =>
        store().db.reader.query(table, orderBy: 'rowid');
    (int, int, int) s() => (
      snap().streak.currentStreak,
      snap().streak.restTickets,
      snap().streak.bestStreak,
    );
    Future<Map<String, StepDayRecord>> calendar() async => {
      for (final d in await store().stepDays('2026-11-01', '2026-12-31'))
        d.date: d,
    };

    /// 前の版が残したデータ：12/1〜[last] に毎日 [steps] 歩（開かなかった日も取得ずみ）。
    /// 最後の同期は [last] の日。食材の受け取りの記録・表示前のおみやげもある
    Future<void> oldVersion(
      String last, {
      int steps = 5000,
      int? lastSteps,
    }) async {
      loc = await tempLocations();
      await open();
      await closeDbContainer(c);
      final raw = await testDbFactory.openDatabase(loc.gameDbPath);
      await raw.execute('ATTACH DATABASE ? AS health', [loc.healthDbPath]);
      var n = 0;
      for (var d = '2026-12-01'; d.compareTo(last) <= 0; d = addDays(d, 1)) {
        final v = d == last ? lastSteps ?? steps : steps;
        if (v >= 1000) n++;
        await raw.insert('health.step_days', {
          'local_date': d,
          'steps': v,
          'max_steps': v,
          'counted_steps': v,
          'energy_applied': v,
          'status': 'open',
        });
        await raw.insert('health.energy_grants', {
          'pet_id': 'pet_001',
          'local_date': d,
          'source': 'measured',
          'amount': v,
          'created_at': d,
          'applied': 1,
        });
        for (final (food, need) in [
          ('kinomi', 1000),
          ('ninjin', 3000),
          ('osakana', 5000),
        ]) {
          if (v < need) continue;
          await raw.insert('grants', {
            'grant_id': 'reward:$d:$food',
            'kind': 'reward',
            'item_id': food,
            'amount': 1,
            'local_date': d,
            'created_at': d,
          });
        }
      }
      await raw.update('streak', {
        'current_streak': n,
        'best_streak': n + 5,
        'rest_tickets': (n ~/ 7).clamp(0, 2),
        'last_success_date': (lastSteps ?? steps) >= 1000
            ? last
            : addDays(last, -1),
        'anchor_date': '2026-11-30',
        'anchor_streak': 0,
        'anchor_run_start': null,
      });
      await raw.update('meta', {
        'max_seen_date': last,
        'ledger_synced_through': last,
        'souvenir_seen_rowid': 1,
      });
      await dropGameV12(raw);
      await raw.execute('PRAGMA main.user_version = 11');
      await raw.close();
    }

    test('最後に開いてから 4 日後に更新：途切れない・過去の分は増えない・前の足あとは残る', () async {
      await oldVersion('2026-12-08'); // 8 日連続・券 1・さいこう 13
      for (final d in ['09', '10', '11', '12']) {
        health.history['2026-12-$d'] = 9000;
      }
      clock.setTo(DateTime(2026, 12, 13, 9));
      await open();
      expect((await rows('meta')).single['daily_rule_from'], '2026-12-13');
      expect(s(), (8, 1, 13), reason: '開いた時点で、まだ何も変わらない');
      expect((await store().pendingSouvenirs()).isEmpty, isFalse);
      final energy = snap().growth.energy;
      final total = snap().totalSteps;
      await walk(1200);
      expect(snap().growth.energy - energy, 1200);
      expect(snap().totalSteps - total, 1200);
      expect(s(), (9, 1, 13));
      final grants = await rows('grants');
      expect(
        grants.where((g) => (g['local_date']! as String) == '2026-12-13'),
        hasLength(1),
      );
      expect(
        grants.map((g) => g['local_date']),
        isNot(anyOf(contains('2026-12-09'), contains('2026-12-12'))),
      );
      expect(health.rangeCalls, isEmpty);
      final days = await calendar();
      expect(days['2026-12-05']!.maxSteps, 5000, reason: '前の版の足あとはそのまま');
      expect(days['2026-12-10']!.isUnopened, isTrue);
      expect(await rows('rest_days'), isEmpty);
    });

    test('更新した日にもう 5,000 歩反映ずみ：増えた分だけ。おみやげ・連続・券も二重にしない', () async {
      await oldVersion('2026-12-07'); // 7 日目で券 1 枚
      clock.setTo(DateTime(2026, 12, 7, 20));
      await open();
      final total = snap().totalSteps;
      final island = snap().island.points;
      final rewards = (await rows('grants')).length;
      Future<int> rewardCount() async =>
          (await rows('grants')).where((g) => g['kind'] == 'reward').length;
      await walk(5000);
      expect(
        (snap().totalSteps, snap().island.points, await rewardCount()),
        (total, island, rewards),
      );
      expect(s(), (7, 1, 12));
      await walk(5600);
      await closeDbContainer(c);
      await open();
      await walk(5600);
      expect(
        (snap().totalSteps, snap().island.points, await rewardCount()),
        (total + 600, island + 600, rewards),
      );
      expect(s(), (7, 1, 12));
    });

    test('最後の日が歩数不足のまま更新：その日で途切れさせない・券も使わない', () async {
      await oldVersion('2026-12-08', lastSteps: 300); // 7 日連続・券 1
      clock.setTo(DateTime(2026, 12, 10, 9));
      await open();
      await walk(1500);
      expect(s(), (8, 1, 12));
    });

    test('前の版で記録だけして判定の前に終わった日があっても、その日の連続を失わない', () async {
      await oldVersion('2026-12-08');
      final raw = await testDbFactory.openDatabase(loc.gameDbPath);
      await raw.update('meta', {'max_seen_date': '2026-12-07'});
      await raw.update('streak', {
        'current_streak': 7,
        'last_success_date': '2026-12-07',
      });
      await raw.close();
      clock.setTo(DateTime(2026, 12, 9, 9));
      await open();
      await walk(1500);
      expect(s(), (9, 1, 13));
    });

    test('切り替えのとちゅうで強制終了：開き直しても 1 回だけ。始めた日は動かない', () async {
      await oldVersion('2026-12-08');
      clock.setTo(DateTime(2026, 12, 9, 9));
      final db = await GameDatabase.open(testDbFactory, loc);
      GameDatabase.debugCrashAt = 'startDailyRule:done';
      await expectLater(DbGameStore.open(db), throwsA(isA<SimulatedCrash>()));
      GameDatabase.debugCrashAt = null;
      await db.close();
      await open();
      expect((await rows('meta')).single['daily_rule_from'], '2026-12-09');
      expect(s(), (8, 1, 13));
      await closeDbContainer(c);
      clock.nextDay();
      await open();
      expect((await rows('meta')).single['daily_rule_from'], '2026-12-09');
    });

    test('起動しただけで（同期の前に）切り替わっている', () async {
      await oldVersion('2026-12-08');
      clock.setTo(DateTime(2026, 12, 9, 9));
      final calls = health.getTodayStepsCalls;
      final r = await AppStartup.run(
        prefs: prefs,
        factory: testDbFactory,
        locate: () async => loc,
      );
      final db = (r.store! as DbGameStore).db;
      expect(
        (await db.reader.query('meta')).single['daily_rule_from'],
        '2026-12-09',
      );
      expect(health.getTodayStepsCalls, calls);
      await db.close();
    });

    test('移行の次の日からは新しい決まり：開かなかった日に券を使う', () async {
      await oldVersion('2026-12-08');
      clock.setTo(DateTime(2026, 12, 9, 9));
      await open();
      await walk(1500);
      clock.advance(const Duration(days: 2));
      health.history['2026-12-10'] = 9000;
      await walk(1500);
      expect(s(), (10, 0, 13));
      expect((await calendar())['2026-12-10']!.rested, isTrue);
    });

    test('お知らせ：前から遊んでいる人だけが対象', () async {
      await oldVersion('2026-12-08');
      clock.setTo(DateTime(2026, 12, 9, 9));
      await open();
      expect(await store().playedBeforeDailyRule(), isTrue);
      await closeDbContainer(c);
      loc = await tempLocations();
      prefs = await preparePrefs();
      await open();
      expect(await store().playedBeforeDailyRule(), isFalse);
    });

    test('お知らせ：公開版（1.x）から直接更新した人にも出す', () async {
      prefs = await preparePrefs();
      await prefs.setInt('lifetime_steps_total', 52340);
      await open();
      expect(await store().playedBeforeDailyRule(), isTrue);
    });
  });

  group('画面', () {
    const days = [
      StepDayRecord(
        date: '2026-12-01',
        steps: 2000,
        maxSteps: 2000,
        status: 'open',
      ),
      StepDayRecord(
        date: '2026-12-02',
        steps: 300,
        maxSteps: 300,
        status: 'open',
      ),
      StepDayRecord(
        date: '2026-12-03',
        steps: null,
        maxSteps: 0,
        status: StepDayRecord.unopened,
      ),
      StepDayRecord(
        date: '2026-12-04',
        steps: null,
        maxSteps: 0,
        status: 'failed',
      ),
      StepDayRecord(
        date: '2026-12-05',
        steps: null,
        maxSteps: 0,
        status: StepDayRecord.unopened,
        rested: true,
      ),
      StepDayRecord(date: '2026-12-06', steps: 0, maxSteps: 0, status: 'open'),
    ];

    testWidgets('カレンダー：5 つの表示を分ける。タップで理由がわかる', (tester) async {
      clock.setTo(DateTime(2026, 12, 8, 9));
      health.permissionStatus = HealthPermissionStatus.requested;
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = createContainerWith(prefs, health, [
        stepDaysProvider.overrideWith(
          (ref) async => {for (final d in days) d.date: d},
        ),
      ]);
      await c.read(healthPermissionProvider.notifier).check();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: RecordsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      for (final (day, m) in [
        (1, '🐾'),
        (2, '・'),
        (3, '―'),
        (4, '？'),
        (5, '🎫'),
        (6, '・'),
      ]) {
        expect(
          find.descendant(
            of: find.byKey(Key('day-2026-12-0$day')),
            matching: find.text(m),
          ),
          findsOneWidget,
          reason: '12/$day',
        );
      }
      expect(find.text(HelpTopics.todayOnly), findsOneWidget);
      Future<String> detail(int day) async {
        await tester.tap(find.byKey(Key('day-2026-12-0$day')));
        await tester.pump();
        return tester.widget<Text>(find.byKey(const Key('day-detail'))).data!;
      }

      expect(await detail(2), contains('300歩'));
      expect(await detail(3), contains('開かなかった'));
      expect(await detail(4), contains('取得できませんでした'));
      expect(await detail(5), allOf(contains('おやすみ券'), contains('開かなかった')));
      expect(
        await detail(6),
        allOf(contains('0歩'), contains('かもしれません')),
        reason: 'iPhone では断定しない',
      );
    });

    testWidgets('ホームを開いたまま 0 時を過ぎたら、1 回だけ同期して新しい日に切り替える', (tester) async {
      await prefs.setBool('intro_shown', true);
      mockAdsPlatformChannel();
      clock.setTo(DateTime(2026, 12, 1, 23, 59, 30));
      health.setSuccess(1500);
      final c = createContainerWith(prefs, health, const []);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      final calls = health.getTodayStepsCalls;
      health.setSuccess(20);
      clock.setTo(DateTime(2026, 12, 2, 0, 0, 1));
      await tester.pump(const Duration(seconds: 31));
      await tester.pump(const Duration(seconds: 1));
      expect(health.getTodayStepsCalls, calls + 1);
      expect(c.read(stepProvider).valueOrNull?.date, '2026-12-02');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('前から遊んでいる人へのお知らせは 1 回だけ', (tester) async {
      await prefs.setBool('intro_shown', true);
      Future<void> show() async {
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              healthRepositoryProvider.overrideWithValue(health),
              gameStoreProvider.overrideWith(
                (ref) => _OldPlayer(
                  ref.watch(localDatasourceProvider),
                  ref.watch(rewardedAdLimiterProvider),
                  repository: ref.watch(gameRepositoryProvider),
                ),
              ),
            ],
            child: MaterialApp(
              home: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () =>
                      showIntroIfNeeded(context, ref, isMounted: () => true),
                  child: const Text('go'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
      }

      await show();
      expect(find.byKey(const Key('daily-steps-notice')), findsOneWidget);
      expect(find.textContaining(HelpTopics.todayOnly), findsOneWidget);
      await tester.tap(find.text('わかった！'));
      await tester.pumpAndSettle();
      await show();
      expect(find.byKey(const Key('daily-steps-notice')), findsNothing);
    });

    test('説明：前の決まり（あとから届く・7 日前まで）が残っていない', () {
      for (final ios in [true, false]) {
        final text = [
          for (final t in HelpTopics.all(isIOS: ios)) ...[t.lead, ...t.points],
        ].join('\n');
        expect(text, isNot(contains('7日前まで')));
        expect(text, isNot(contains('次に開いたときにとどきます')));
        expect(text, contains(HelpTopics.todayOnly));
      }
    });
  });
}

ProviderContainer createContainerWith(
  SharedPreferences prefs,
  FakeHealthRepository health,
  List<Override> overrides,
) {
  final c = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      healthRepositoryProvider.overrideWithValue(health),
      ...overrides,
    ],
  );
  addTearDown(c.dispose);
  return c;
}
