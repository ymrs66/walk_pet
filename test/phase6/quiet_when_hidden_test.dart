// 見えていない間は、ホームの演出を止める。見えている間も、画面全体を描き直さない（報告書131）。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/db/dev_sandbox.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/home_life.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/presentation/providers/ad_providers.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_stage.dart';
import 'package:walk_pet/presentation/widgets/pet2/pet_sprite.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import '../phase4/audio_service_test.dart' show FakeAudioBackend;

void main() {
  late ProviderContainer c;

  /// ホームの演出が作ったタイマーの、動いた回数
  var fired = 0;
  final zone = ZoneSpecification(
    createTimer: (_, parent, z, d, f) {
      final ours = _fromHome();
      return parent.createTimer(z, d, () {
        if (ours) fired++;
        f();
      });
    },
    createPeriodicTimer: (_, parent, z, d, f) {
      final ours = _fromHome();
      return parent.createPeriodicTimer(z, d, (t) {
        if (ours) fired++;
        f(t);
      });
    },
  );

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await t.pump(const Duration(milliseconds: 60));
    }
    await t.pump(const Duration(seconds: 2));
  }

  Future<void> open(WidgetTester t) async {
    mockAdsPlatformChannel();
    final clock = FakeClock(DateTime(2026, 12, 12, 11))..install();
    addTearDown(clock.uninstall);
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    DevSandbox.active.value = true;
    addTearDown(() => DevSandbox.active.value = false);
    await t.runAsync(() async {
      c = await createDbContainer(
        prefs: await preparePrefs({
          'onboarding_completed': true,
          'intro_shown': true,
        }),
        health: FakeHealthRepository(steps: 0),
        locations: await tempLocations(),
        overrides: [
          petAssetCatalogProvider.overrideWith(
            (ref) => PetAssetCatalog(
              PetAssetCatalog.parse(
                File('assets/pets/manifest.json').readAsStringSync(),
              ),
            ),
          ),
          audioBackendProvider.overrideWithValue(FakeAudioBackend()),
        ],
      );
      final store = c.read(gameStoreProvider) as DbGameStore;
      await store.debugSetGrowth(GrowthStage.child, null);
      await store.markEvolutionSeen(store.snapshot.growth.id);
      await store.debugRest();
      await store.debugSetSatiety(60);
    });
    c.read(dayPhaseOverrideProvider.notifier).state = DayPhase.day;
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: GameHomeShell(
            adsReady: false,
            onWatchRewarded: () async {},
            onShowSouvenirs: () async {},
            onRequestPermission: () async {},
          ),
        ),
      ),
    );
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 6));
  }

  /// [seconds] のあいだの、コマの数と、ホームのタイマーの回数
  Future<(int, int)> watch(WidgetTester t, int seconds) async {
    var frames = 0;
    fired = 0;
    for (var i = 0; i < seconds * 25; i++) {
      if (t.binding.hasScheduledFrame) frames++;
      await t.pump(const Duration(milliseconds: 40));
    }
    return (frames, fired);
  }

  /// 見えなくなったあとの様子。とちゅうだった 1 回きりのもの（表情の終わりなど）が
  /// 終わってから数える：そのあとは、くり返すものが何も残らない
  Future<(int, int)> hidden(WidgetTester t) async {
    final first = await watch(t, 15);
    expect(first.$2, lessThanOrEqualTo(3));
    return watch(t, 60);
  }

  /// 1 コマで描き直した部品の数（平均）
  Future<double> painted(WidgetTester t, int frames) async {
    var n = 0;
    debugOnProfilePaint = (_) => n++;
    for (var i = 0; i < frames; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    debugOnProfilePaint = null;
    return n / frames;
  }

  Future<void> tab(WidgetTester t, int i) async {
    final r = t.getRect(find.byType(NavigationBar));
    await t.tapAt(Offset(r.left + r.width * (i + 0.5) / 5, r.center.dy));
    await settle(t);
  }

  void inZone(String name, Future<void> Function(WidgetTester t) body) =>
      testWidgets(
        name,
        (t) => runZoned(() => body(t), zoneSpecification: zone),
      );

  bool alive(WidgetTester t) => t
      .widget<HomeStage>(find.byType(HomeStage, skipOffstage: false))
      .controller
      .alive;

  inZone('ほかのタブ：ホームのタイマーも動きも止まる。もどると動く', (t) async {
    await open(t);
    final (frames, timers) = await watch(t, 30);
    expect(frames, greaterThan(700), reason: '見えている間は動いている');
    expect(timers, greaterThan(10));
    for (final i in [1, 2, 3, 4]) {
      await tab(t, i);
      final (frames, timers) = await hidden(t);
      expect(timers, 0, reason: 'タブ $i');
      // 島（1）は、霧が動く。ほかは、何も描かない
      if (i != 1) expect(frames, 0, reason: 'タブ $i');
      expect(alive(t), isFalse);
    }
    await tab(t, 0);
    expect(alive(t), isTrue);
    expect((await watch(t, 30)).$2, greaterThan(10));
    await close(t);
  });

  inZone('全画面の画面が上に重なっている間も止まる。閉じると動く', (t) async {
    await open(t);
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('上の画面')),
        ),
      ),
    );
    await settle(t);
    expect(alive(t), isFalse);
    expect(await hidden(t), (0, 0));
    nav.pop();
    await settle(t);
    expect(alive(t), isTrue);
    expect((await watch(t, 30)).$2, greaterThan(10));
    await close(t);
  });

  inZone('裏・全画面広告の間も止まる。もどると動く', (t) async {
    await open(t);
    const away = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    for (final s in away) {
      t.binding.handleAppLifecycleStateChanged(s);
      await t.pump(const Duration(seconds: 1));
      expect(await hidden(t), (0, 0), reason: s.name);
    }
    for (final s in [...away.reversed.skip(1), AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await settle(t);
    expect((await watch(t, 30)).$1, greaterThan(700));
    final gate = c.read(fullScreenAdGateProvider).showing;
    gate.value = true;
    await settle(t);
    expect(await hidden(t), (0, 0), reason: '広告の下では動かさない');
    gate.value = false;
    await settle(t);
    expect((await watch(t, 30)).$1, greaterThan(700));
    await close(t);
  });

  inZone('ペットが動いても、描き直すのはペットのまわりだけ（画面全体にしない）', (t) async {
    await open(t);
    expect(await painted(t, 100), lessThan(60), reason: '立っているとき');
    c.read(homeLifeDevProvider.notifier).state = const HomeLifeDevRequest(
      1,
      HomeMove.pace,
    );
    await t.pump(const Duration(milliseconds: 300));
    expect(await painted(t, 100), lessThan(60), reason: '歩いているとき');
    await tab(t, 1);
    expect(await painted(t, 100), lessThan(100), reason: '島');
    await close(t);
  });
}

/// ホームの演出の部品から作られたか
bool _fromHome() => StackTrace.current.toString().contains(
  RegExp(r'pet2/|game/(home_tab|idle_behavior|scene_director)'),
);
