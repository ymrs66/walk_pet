// Phase 6-5：当日にアプリを開いて確認した歩数だけを反映する（報告書121・122）。
// 番号は依頼の「自動テスト 14 ケース」。前の版からの移行（11）と画面は daily_steps_migration_test。

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/core/app_foreground.dart';
import 'package:walk_pet/data/datasources/health_datasource.dart';
import 'package:walk_pet/data/db/db_schema.dart';
import 'package:walk_pet/data/db/dev_sandbox.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/models/health_permission_status.dart';
import 'package:walk_pet/data/repositories/health_repository.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/items/special_items.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/domain/services/walk_streak.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

/// 取得中に時計を進められる、本物の Repository 用の入口
class _SlowDatasource extends HealthDatasource {
  _SlowDatasource(this.during, this.steps);
  final void Function() during;
  final int steps;
  (DateTime, DateTime)? range;

  @override
  Future<int?> getTotalStepsInRange(DateTime start, DateTime end) async {
    range = (start, end);
    during();
    return steps;
  }
}

void main() {
  const h = DbSchema.healthAlias;
  late FakeClock clock;
  late FakeHealthRepository health;
  late SharedPreferences prefs;
  late StorageLocations loc;
  late ProviderContainer c;
  var foreground = true;

  Future<void> open() async {
    c = await createDbContainer(prefs: prefs, health: health, locations: loc);
    c.listen(stepProvider, (_, _) {});
  }

  Future<void> relaunch() async {
    await closeDbContainer(c);
    await open();
  }

  DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
  GameSnapshot snap() => store().snapshot;
  Future<HomeSyncResult> sync([SyncReason r = SyncReason.launch]) =>
      c.read(gameActionsProvider).sync(r);
  Future<HomeSyncResult> walk(int steps) {
    health.setSuccess(steps);
    return sync(); // 起動の同期（許可の確認から）
  }

  int foods() => snap().inventory.fold(0, (n, i) => n + i.count);
  Future<List<Map<String, Object?>>> rows(String table) =>
      store().db.reader.query(table, orderBy: 'rowid');

  /// 歩数で増える物ぜんぶ（反映されなかったことを 1 度に確かめる）
  Map<String, Object?> progress({bool streak = true}) => {
    'energy': snap().growth.energy,
    'island': snap().island.points,
    'foods': foods(),
    'finds': snap().islandFinds.length,
    'total': snap().totalSteps,
    'best': snap().streak.bestStreak,
    'tickets': snap().streak.restTickets,
    if (streak) 'streak': snap().streak.currentStreak,
  };

  Future<Map<String, StepDayRecord>> calendar() async => {
    for (final d in await store().stepDays('2026-11-01', '2026-12-31'))
      d.date: d,
  };

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 1, 9))..install();
    addTearDown(clock.uninstall);
    foreground = true;
    AppForeground.setForTesting(() => foreground);
    addTearDown(AppForeground.reset);
    health = FakeHealthRepository(steps: 0);
    prefs = await preparePrefs();
    loc = await tempLocations();
    await open();
    await store().debugSetGrowth(GrowthStage.baby, null);
  });

  group('歩数の反映', () {
    for (final gap in [1, 9, 45]) {
      test('1・2・3. $gap 日開かずに毎日 8,000 歩：次に開いても過去の分は何も増えない', () async {
        await walk(2000);
        final before = progress(streak: false)..remove('finds');
        final finds = await rows('island_finds');
        for (var i = 1; i <= gap; i++) {
          health.history[addDays('2026-12-01', i)] = 8000;
        }
        health.history['2026-12-01'] = 9000; // 開いたあとに歩いた分
        clock.advance(Duration(days: gap + 1));
        await walk(0);
        expect(
          progress(streak: false)..remove('finds'),
          before,
          reason: '過去の日の歩数では何も増えず、減りもしない',
        );
        // 画面には直近 7 日の分が出るので、保存してある行そのもので比べる
        expect(await rows('island_finds'), finds);
        expect(snap().streak.currentStreak, 0);
        expect(health.rangeCalls, isEmpty, reason: '過去の日を取りに行かない');
        await relaunch();
        await sync();
        expect(snap().totalSteps, 2000);
        final days = await calendar();
        expect(days['2026-12-02']!.isUnopened, isTrue);
        expect(
          days.values.where((d) => d.maxSteps >= 1000).map((d) => d.date),
          ['2026-12-01'],
          reason: '足あとは開いた日だけ',
        );
      });
    }

    test('4・12. 同じ日に何度開いても、増えた分だけ（再起動・復帰・手動）', () async {
      await walk(1200);
      final base = snap().growth.energy;
      await relaunch();
      await walk(1200);
      clock.advance(const Duration(minutes: 5));
      await sync(SyncReason.resume);
      expect(snap().growth.energy, base);
      expect((foods(), snap().islandFinds.length), (1, 0));
      await walk(4100);
      await relaunch();
      await walk(4100);
      expect(snap().growth.energy - base, 2900);
      expect(snap().island.points, 4100);
      expect((foods(), snap().islandFinds.length), (2, 2));
      final grants = await rows('$h.energy_grants');
      expect(
        grants.where((g) => g['source'] == 'measured').map((g) => g['amount']),
        [1200, 2900],
      );
    });

    for (final point in [
      'recordSteps:stepDay',
      'recordSteps:beforeCommit',
      'settleWalks:rewards',
      'settleWalks:energy',
      'settleWalks:streak',
      'settleWalks:beforeCommit',
    ]) {
      test('12. $point で強制終了：開き直すと 1 回だけ届く', () async {
        health.setSuccess(5200);
        GameDatabase.debugCrashAt = point;
        await expectLater(sync(), throwsA(isA<SimulatedCrash>()));
        GameDatabase.debugCrashAt = null;
        await relaunch();
        await sync();
        await sync(SyncReason.manual);
        expect(snap().totalSteps, 5200);
        expect(snap().island.points, 5200);
        expect((foods(), snap().islandFinds.length), (3, 2));
        expect(snap().streak.currentStreak, 1);
      });
    }

    test('5. 裏にいるあいだは何もしない（日付が変わっても）。開いたら今日の分だけ', () async {
      await walk(1500);
      final before = progress();
      foreground = false;
      health.setSuccess(9000);
      final calls = health.getTodayStepsCalls;
      clock.advance(const Duration(hours: 1));
      await sync(SyncReason.resume);
      clock.setTo(DateTime(2026, 12, 2, 8));
      health.history['2026-12-01'] = 9000;
      await sync(SyncReason.manual);
      expect(health.getTodayStepsCalls, calls, reason: '歩数も取りに行かない');
      expect(progress(), before);
      expect(await rows('$h.step_days'), hasLength(1));
      foreground = true;
      await walk(1100);
      expect(snap().totalSteps, 2600);
      expect(snap().streak.currentStreak, 2);
    });

    test('5. 取得のとちゅうで裏へ回った：反映しない。戻ってきたら、待たずにもう一度取得する', () async {
      health
        ..setSuccess(3000)
        ..delay = const Duration(milliseconds: 20);
      final first = sync();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      foreground = false;
      await first;
      expect((snap().totalSteps, foods()), (0, 0));
      expect((await rows('$h.step_days')).single['steps'], isNull);
      foreground = true;
      await sync(SyncReason.resume);
      expect((snap().totalSteps, foods()), (3000, 2));
    });

    test('5. 裏へ回って終わりかけの同期に、復帰の同期が重なっても取りこぼさない', () async {
      health.setSuccess(3000);
      foreground = false;
      final first = sync(); // 裏なので何もせずに終わる
      foreground = true;
      final second = sync(SyncReason.resume);
      await Future.wait([first, second]);
      expect(snap().totalSteps, 3000);
    });

    test('6. 前面のまま 0 時をまたいで取得：前の日の歩数を今日の歩数にしない', () async {
      await walk(2000);
      clock.setTo(DateTime(2026, 12, 1, 23, 59, 59));
      health
        ..delay = const Duration(milliseconds: 20)
        ..enqueue(FakeStepOutcome.success, steps: 8000) // 12/1 の値
        ..enqueue(FakeStepOutcome.success, steps: 10); // 12/2 の値
      final pending = sync(SyncReason.manual);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      clock.setTo(DateTime(2026, 12, 2, 0, 0, 1));
      await pending;
      final days = await calendar();
      expect(days['2026-12-01']!.maxSteps, 2000, reason: '日付が変わる前に確認した分');
      expect(days['2026-12-02']!.maxSteps, 10);
      expect(snap().totalSteps, 2010);
    });

    test('6. 1 回も確認できないまま 0 時をまたいだ：前の日は「取得失敗」（開かなかった日ではない）', () async {
      clock.setTo(DateTime(2026, 12, 1, 23, 59, 59));
      health
        ..delay = const Duration(milliseconds: 20)
        ..enqueue(FakeStepOutcome.success, steps: 8000)
        ..enqueue(FakeStepOutcome.success, steps: 0);
      final pending = sync();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      clock.setTo(DateTime(2026, 12, 2, 0, 0, 1));
      await pending;
      final d = (await calendar())['2026-12-01']!;
      expect((d.known, d.isUnopened), (false, false));
      expect(snap().totalSteps, 0);
    });

    test('6. 記録の直前に日付が変わっても、古い結果は保存しない（書き込みの中でもう一度確かめる）', () async {
      final s = await health.getTodaySteps();
      clock.setTo(DateTime(2026, 12, 2, 0, 0, 1));
      expect(
        await store().recordSteps(s.copyWith(steps: 8000), health),
        isFalse,
      );
      expect((await rows('$h.step_days')).single['steps'], isNull);
      expect(snap().totalSteps, 0);
    });

    test('6. 本物の Repository：日付と区間は取得を始めたときのもの', () async {
      clock.setTo(DateTime(2026, 12, 9, 23, 59, 59));
      final ds = _SlowDatasource(
        () => clock.setTo(DateTime(2026, 12, 10, 0, 0, 1)),
        8000,
      );
      final r = await RealHealthRepository(ds).getTodaySteps();
      expect((r.date, r.steps), ('2026-12-09', 8000));
      expect(ds.range, (
        DateTime(2026, 12, 9),
        DateTime(2026, 12, 9, 23, 59, 59),
      ));
    });

    test('7. 取得失敗は 0 歩にしない。同じ日に取れたら反映、次の日には反映しない', () async {
      health.setFailure();
      final r = await c
          .read(stepSyncCoordinatorProvider)
          .sync(SyncReason.launch);
      expect(r.succeeded, isFalse);
      var d = (await calendar())['2026-12-01'];
      expect(d!.known, isFalse);
      await walk(3000);
      d = (await calendar())['2026-12-01'];
      expect((d!.known, d.maxSteps), (true, 3000));
      clock.nextDay();
      health.setFailure();
      await sync();
      clock.nextDay();
      health.history['2026-12-02'] = 7000;
      await walk(0);
      expect(snap().totalSteps, 3000);
      d = (await calendar())['2026-12-02'];
      expect((d!.known, d.isUnopened), (false, false));
    });

    test('7. 正常に取得した 0 歩は「0 歩」。失敗とは別', () async {
      await walk(0);
      final d = (await calendar())['2026-12-01']!;
      expect((d.known, d.steps, d.isUnopened), (true, 0, false));
    });

    test('8. 時計を戻しているあいだは何も変えない。元に戻したら差分だけ', () async {
      await walk(1500);
      clock.nextDay();
      await walk(1200);
      final before = progress();
      clock.setTo(DateTime(2026, 12, 1, 20));
      await walk(9000);
      expect(progress(), before);
      clock.setTo(DateTime(2026, 12, 2, 21));
      await walk(2200);
      expect(snap().totalSteps, 3700);
      expect(snap().streak.currentStreak, 2);
    });

    test(
      '8. 取得のとちゅうでタイムゾーンが変わったら、その結果は捨てて取り直す',
      () async {
        health
          ..delay = const Duration(milliseconds: 20)
          ..enqueue(FakeStepOutcome.success, steps: 8000)
          ..enqueue(FakeStepOutcome.success, steps: 600);
        final pending = sync();
        await Future<void>.delayed(const Duration(milliseconds: 5));
        clock.setTo(DateTime.utc(2026, 12, 1, 9)); // 日付は同じ・時差だけちがう
        await pending;
        expect(snap().totalSteps, 600);
      },
      skip: DateTime(2026, 12, 1).timeZoneOffset == Duration.zero
          ? 'UTC の端末では時差を変えられない'
          : false,
    );

    test('10. 歩数ブースト：開かなかった日の歩数では減らない・効かない', () async {
      final boost = SpecialItems.byId('boost_shoes')!;
      await walk(1000);
      await store().debugAddSpecialItem(boost.id, 1);
      await c.read(gameActionsProvider).useSpecialItem(boost.id);
      final e0 = snap().growth.energy;
      clock.nextDay();
      health.history['2026-12-02'] = 8000;
      clock.nextDay();
      await walk(0);
      expect(snap().boosts.single.used, 0);
      expect(snap().growth.energy, e0);
      await walk(500);
      await walk(500);
      expect(snap().boosts.single.used, 500);
      expect(
        snap().growth.energy - e0,
        500 + SpecialItems.extraFor(0, 500, boost.rate),
      );
    });

    test('13. Android で許可がない日：開いたが取得できなかった日。許可したら今日の分だけ', () async {
      health.permissionStatus = HealthPermissionStatus.denied;
      health.setSuccess(4000);
      final calls = health.getTodayStepsCalls;
      await sync();
      expect(health.getTodayStepsCalls, calls);
      final d = (await calendar())['2026-12-01']!;
      expect((d.known, d.isUnopened), (false, false));
      clock.nextDay();
      health.permissionStatus = HealthPermissionStatus.granted;
      await sync();
      expect(snap().totalSteps, 4000);
    });

    test('13. iPhone（許可を求めたことだけわかる）：0 歩は 0 歩として記録し、歩けば数える', () async {
      health.permissionStatus = HealthPermissionStatus.requested;
      await sync();
      final d = (await calendar())['2026-12-01']!;
      expect((d.known, d.steps), (true, 0));
      await walk(1200);
      expect(snap().streak.currentStreak, 1);
    });

    test('14. 開発用データとふだんのデータ：新しい決まりも別々。互いに変わらない', () async {
      await walk(2500);
      final before = progress();
      clock.nextDay();
      final dev = await DevSandbox.open(testDbFactory, loc);
      final s = await health.getTodaySteps();
      await dev.recordSteps(s.copyWith(steps: 700), health);
      await dev.settleWalks(todaySteps: 700, date: s.date);
      expect(dev.snapshot.totalSteps, 700);
      final meta = (await dev.db.reader.query('meta')).single;
      expect(meta['daily_rule_from'], '2026-12-02');
      await dev.db.close();
      await relaunch();
      expect(progress(), before);
      expect((await rows('meta')).single['daily_rule_from'], '2026-12-01');
    });
  });

  group('9. 連続記録・おやすみ券', () {
    /// [n] 日続けて 1,500 歩（毎日開く）。終わりは次の日の朝
    Future<void> streakOf(int n) async {
      for (var i = 0; i < n; i++) {
        await walk(1500);
        clock.nextDay();
      }
    }

    (int, int, int) s() => (
      snap().streak.currentStreak,
      snap().streak.restTickets,
      snap().streak.bestStreak,
    );
    Future<List<Object?>> rest() async =>
        (await rows('rest_days')).map((r) => r['local_date']).toList();

    test('開かなかった 1 日：券を 1 枚使って続く。なければ 0 に戻り、さいこうは残る', () async {
      await streakOf(7); // 12/1〜7 → 券 1 枚。今 12/8
      clock.nextDay(); // 12/8 は開かない
      await walk(1500);
      expect(s(), (8, 0, 8));
      expect(await rest(), ['2026-12-08']);
      final d = (await calendar())['2026-12-08']!;
      expect((d.rested, d.isUnopened), (true, true));
      clock.advance(const Duration(days: 2)); // 12/10 は開かない・券なし
      await walk(1500);
      expect(s(), (1, 0, 8));
      expect((await calendar())['2026-12-10']!.rested, isFalse);
    });

    test('全部の日を補えない：券は使わずに残り、連続だけ 0 に戻る。くり返し開いても同じ', () async {
      await streakOf(14); // 券 2 枚。今 12/15
      expect(s(), (14, 2, 14));
      clock.advance(const Duration(days: 3)); // 12/15〜17 は開かない
      await walk(0);
      expect(s(), (0, 2, 14));
      expect(await rest(), isEmpty);
      await relaunch();
      await sync();
      expect(s(), (0, 2, 14));
      await walk(1500);
      expect(s(), (1, 2, 14));
    });

    test('ちょうど 2 日は、2 枚で守れる', () async {
      await streakOf(14);
      clock.advance(const Duration(days: 2));
      await walk(0);
      expect(s(), (14, 0, 14));
      expect(await rest(), ['2026-12-15', '2026-12-16']);
      await relaunch();
      await walk(1500);
      expect(s(), (15, 0, 15), reason: '二重に使わない');
    });

    test('未確認・歩数不足・取得失敗がまざった空白：失敗の日は数えず、残りを券で補えるか見る', () async {
      await streakOf(14); // 券 2 枚。今 12/15
      await walk(300); // 12/15 歩数不足
      clock.nextDay();
      health.setFailure(); // 12/16 取得失敗
      await sync();
      expect(s(), (14, 1, 14), reason: '12/15 の分だけ使った');
      clock.advance(const Duration(days: 2)); // 12/17 は開かない
      await walk(1500);
      expect(s(), (15, 0, 15));
      expect(await rest(), ['2026-12-15', '2026-12-17']);
    });

    test('純粋な関数：まとめて判定するときも、券が要る日だけを数える', () {
      WalkStreakResult run(int tickets) => WalkStreak.compute(
        anchor: WalkStreakAnchor(
          date: '2026-12-01',
          streak: 10,
          runStart: '2026-11-22',
          tickets: tickets,
        ),
        days: const {
          '2026-12-02': WalkDay(maxSteps: 400, hasValue: true), // 歩数不足
          '2026-12-03': WalkDay(maxSteps: 0, hasValue: false), // 取得失敗
          // 12/4 は未確認
          '2026-12-05': WalkDay(maxSteps: 0, hasValue: false),
        },
        ledgerStart: '2026-11-01',
        today: '2026-12-06',
      );
      final ok = run(2);
      expect((ok.streak, ok.tickets), (10, 0));
      expect(ok.restDays, ['2026-12-02', '2026-12-04']);
      final short = run(1);
      expect((short.streak, short.tickets, short.best), (0, 1, 10));
      expect(short.restDays, isEmpty);
    });

    test('もう判定した日は変わらない：使った券は、あとで途切れても戻らない', () async {
      await streakOf(7); // 券 1 枚。今 12/8
      await walk(200);
      clock.nextDay();
      await walk(200); // 12/8 に券を使った
      expect(s(), (7, 0, 7));
      clock.nextDay();
      await walk(0); // 12/9 は券がない
      expect(s(), (0, 0, 7));
      expect(await rest(), ['2026-12-08']);
    });

    test('開かなくても、なかよし度・姿・持ち物・開いたエリアは減らない', () async {
      await store().debugSetAffinity(40);
      await store().debugUnlockArea('forest');
      await walk(3200);
      final before = snap();
      clock.advance(const Duration(days: 60));
      await walk(0);
      final now = snap();
      expect(now.growth.affinity, before.growth.affinity);
      expect(now.growth.stage, before.growth.stage);
      expect(now.growth.energy, before.growth.energy);
      expect(now.island.unlocked, before.island.unlocked);
      expect(foods(), before.inventory.fold<int>(0, (n, i) => n + i.count));
    });

    test('歩数の記録を削除しても、その日までの連続記録・券は残る', () async {
      await streakOf(7);
      await walk(1500); // 12/8
      expect(s(), (8, 1, 8));
      await store().eraseHealthData();
      await walk(1600);
      expect(s(), (8, 1, 8));
      clock.nextDay();
      await walk(1500);
      expect(s(), (9, 1, 9));
    });
  });

  test('前面の判定：見えているあいだだけ', () {
    expect(AppForeground.isForeground(AppLifecycleState.resumed), isTrue);
    expect(AppForeground.isForeground(AppLifecycleState.inactive), isTrue);
    expect(AppForeground.isForeground(AppLifecycleState.hidden), isFalse);
    expect(AppForeground.isForeground(AppLifecycleState.paused), isFalse);
    expect(AppForeground.isForeground(AppLifecycleState.detached), isFalse);
  });
}
