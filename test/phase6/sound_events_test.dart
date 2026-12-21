// Phase 6-2：画面の操作・演出で、決まった効果音が 1 回ずつ選ばれる（報告書118）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/presentation/screens/game/home_tab.dart'
    show FoodChoice;
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/audio/audio_catalog.dart';
import 'package:walk_pet/domain/audio/audio_service.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import '../phase4/audio_service_test.dart' show FakeAudioBackend;

void main() {
  late FakeAudioBackend audio;
  late ProviderContainer c;
  late DbGameStore store;

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  /// 音源は置いていない環境でも同じ結果になるよう、一覧を差し替える
  Future<void> open(
    WidgetTester t, {
    required Future<void> Function() prepare,
    bool seOn = true,
  }) async {
    mockAdsPlatformChannel();
    final clock = FakeClock(DateTime(2026, 12, 18, 10))..install();
    addTearDown(clock.uninstall);
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    audio = FakeAudioBackend();
    final service = AudioService(
      backend: audio,
      settings: AudioSettings(bgmOn: true, seOn: seOn),
      listAssets: () async => [
        for (final b in BgmTrack.values) 'assets/audio/${b.file}.m4a',
        for (final s in SoundEffect.values) 'assets/audio/${s.file}.wav',
      ],
      fade: Duration.zero,
    );
    await t.runAsync(() async {
      c = await createDbContainer(
        prefs: await preparePrefs({
          'onboarding_completed': true,
          'intro_shown': true,
        }),
        health: FakeHealthRepository(steps: 0),
        locations: await tempLocations(),
        overrides: [audioServiceProvider.overrideWithValue(service)],
      );
      store = c.read(gameStoreProvider) as DbGameStore;
      await prepare();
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
    await settle(t);
  }

  Iterable<String> played() => audio.log.where((l) => l.startsWith('se '));

  Future<void> close(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  }

  testWidgets('たまごからの孵化は、孵化の音（効果音がオフでも、BGM がオンなら鳴る）', (t) async {
    await open(
      t,
      seOn: false,
      prepare: () => store.debugAddEnergy(GrowthConfig.of('sanpodori').baby),
    );
    expect(store.snapshot.growth.stageSeen, GrowthStage.egg);
    await t.pump(const Duration(seconds: 1));
    expect(played(), ['se audio/se_hatch.wav']);
    await close(t);
  });

  testWidgets('ベビーからこどもへの進化は、進化のジングル', (t) async {
    await open(
      t,
      seOn: false,
      prepare: () async {
        await store.debugSetGrowth(GrowthStage.baby, null);
        await store.debugAddEnergy(GrowthConfig.of('sanpodori').child);
      },
    );
    await t.pump(const Duration(seconds: 1));
    expect(played(), ['se audio/bgm_evolve.m4a']);
    await close(t);
  });

  for (final (food, sound) in [('osakana', 'se_feed'), ('kinomi', 'se_love')]) {
    testWidgets('ごはん（$food）は $sound が 1 回', (t) async {
      await open(
        t,
        prepare: () async {
          await store.debugSetGrowth(GrowthStage.child, null);
          await store.markEvolutionSeen(store.snapshot.growth.id);
          await store.debugAddFood(food);
          await store.debugRest();
        },
      );
      await t.pump(const Duration(seconds: 5));
      await settle(t);
      audio.log.clear();
      await t.tap(find.text('ごはん').first);
      await settle(t);
      await t.tap(find.byType(FoodChoice).first);
      await settle(t);
      expect(played(), ['se audio/$sound.wav']);
      await close(t);
    });
  }

  for (final on in [true, false]) {
    testWidgets('なでる：効果音${on ? 'オンなら 1 回鳴る' : 'オフなら鳴らない'}', (t) async {
      await open(
        t,
        seOn: on,
        prepare: () async {
          await store.debugSetGrowth(GrowthStage.child, null);
          await store.markEvolutionSeen(store.snapshot.growth.id);
          await store.debugRest();
        },
      );
      await t.pump(const Duration(seconds: 5));
      await settle(t);
      audio.log.clear();
      await t.tap(find.byType(LivelyPet).first);
      await settle(t);
      expect(played(), on ? ['se audio/se_pet.wav'] : isEmpty);
      await close(t);
    });
  }
}
