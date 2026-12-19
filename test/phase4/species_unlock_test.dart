// Phase 4i：追加の 8 種族・エリアの解放による新しい種族（報告書 94）。
// 公開の設定と解放の条件を分けること・初期 3 種族の探索の結果が変わらないこと・
// 新しい得意が有利になりすぎないこと・公開前の種族が本番のデータに入らないこと。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/db/dev_sandbox.dart';
import 'package:walk_pet/data/models/streak_state.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/idle_talk.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/egg_select_screen.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

const _added = [
  'pokke',
  'koromichi',
  'mofuashi',
  'yomichiboshi',
  'chizurin',
  'fairy',
  'werewolf',
  'dwarf',
];

List<ExplorationFind> _explore(String species, {int days = 1500}) => [
  for (var d = 0; d < days; d++)
    ...IslandExploration.explore(
      date: 'd$d',
      steps: 10000,
      unlocked: {for (final a in IslandCatalog.areas) a.id},
      explorers: [
        IslandExplorer(
          id: 'a',
          name: 'a',
          speciesId: species,
          stage: GrowthStage.adult,
        ),
      ],
    ),
];

void main() {
  group('決まり', () {
    test('解放の条件（指示どおり）。草原＝初期 3 種族', () {
      String at(String id) => SpeciesCatalog.byId(id).unlockArea;
      for (final s in SpeciesCatalog.all.where((s) => s.initial)) {
        expect(s.unlockArea, 'meadow');
      }
      expect(at('fairy'), 'forest');
      expect(at('koromichi'), 'river');
      expect(at('dwarf'), 'river');
      expect(at('pokke'), 'hill');
      expect(at('mofuashi'), 'hill');
      expect(at('yomichiboshi'), 'cape');
      expect(at('werewolf'), 'cape');
      expect(at('chizurin'), 'lighthouse');
      for (final s in SpeciesCatalog.all) {
        expect(IslandCatalog.areas.map((a) => a.id), contains(s.unlockArea));
      }
    });

    test('公開の設定と解放は別：エリアが開いていても、公開前の種族は迎えられない', () {
      final all = {for (final a in IslandCatalog.areas) a.id};
      expect(SpeciesCatalog.released.map((s) => s.id), [
        'sanpodori',
        'ashipo',
        'arukinoko',
      ]);
      for (final id in _added) {
        expect(SpeciesCatalog.byId(id).released, isFalse, reason: id);
        expect(SpeciesCatalog.unlocked(SpeciesCatalog.byId(id), all), isTrue);
        expect(SpeciesCatalog.canAdopt(id, all), isFalse, reason: id);
        expect(
          SpeciesCatalog.canAdopt(id, all, includeCandidates: true),
          isTrue,
        );
        expect(
          SpeciesCatalog.canAdopt(id, {'meadow'}, includeCandidates: true),
          isFalse,
          reason: '$id：エリアがまだ',
        );
      }
      expect(SpeciesCatalog.canAdopt('ashipo', const {}), isTrue);
      expect(
        SpeciesCatalog.canAdopt('no_such', all, includeCandidates: true),
        isFalse,
      );
      expect(SpeciesCatalog.unlockedBy(['river']), isEmpty);
      expect(
        SpeciesCatalog.unlockedBy([
          'river',
        ], includeCandidates: true).map((s) => s.id),
        ['koromichi', 'dwarf'],
      );
    });

    test('ゆめのすがたと独立した種族は、図鑑のキーが別', () {
      for (final f in DreamForm.all) {
        expect(DiscoveryKey.form(f.id), isNot(DiscoveryKey.species(f.id)));
        expect(f.name, isNot(SpeciesCatalog.byId(f.id).name));
      }
    });

    test('新しい種族だけのセリフは性格のセリフに足す。初期 3 種族は今までどおり', () {
      for (final id in _added) {
        expect(IdleLines.bySpecies[id], isNotNull, reason: id);
        final c = IdleContext(
          personality: Personalities.of(id),
          closeness: Closeness.friend,
          time: IdleTime.day,
          speciesId: id,
        );
        final base = IdleLines.of(c.personality, IdleTopic.musing);
        final lines = IdleTalk.lines(c, IdleTopic.musing);
        expect(lines, containsAll(base));
        expect(lines.length, greaterThan(base.length), reason: id);
      }
      for (final s in SpeciesCatalog.all.where((s) => s.initial)) {
        expect(IdleLines.bySpecies[s.id], isNull);
      }
    });
  });

  group('探索の得意', () {
    test('得意な素材は、本当にある ふつうの素材', () {
      for (final e in IslandCatalog.abilities.entries) {
        for (final m in e.value.preferMaterials) {
          expect(IslandCatalog.materialOrNull(m)?.rare, isFalse, reason: m);
        }
      }
    });

    test('夜の探索：実際の時刻は使わず、日付と回だけで決まる。およそ 3 回に 1 回', () {
      expect(IslandTime.of('2026-12-11', 2), IslandTime.of('2026-12-11', 2));
      var night = 0;
      for (var d = 0; d < 1000; d++) {
        for (var s = 0; s < 5; s++) {
          if (IslandTime.of('x$d', s) == IslandTime.night) night++;
        }
      }
      expect(night / 5000, inInclusiveRange(0.28, 0.39));
    });

    test('新しい 8 種族は、初期 3 種族より有利になりすぎない（見つける数・めずらしい物）', () {
      double count(List<ExplorationFind> f) =>
          f.fold(0, (n, x) => n + x.count) / f.length;
      double rare(List<ExplorationFind> f) =>
          f.where((x) => x.rare).length / f.length;
      final base = [
        for (final s in SpeciesCatalog.all)
          if (s.initial) _explore(s.id),
      ];
      final maxCount = base.map(count).reduce((a, b) => a > b ? a : b);
      final maxRare = base.map(rare).reduce((a, b) => a > b ? a : b);
      for (final id in _added) {
        final f = _explore(id);
        expect(f.any((x) => x.abilityUsed), isTrue, reason: id);
        expect(count(f), lessThanOrEqualTo(maxCount + 0.01), reason: id);
        expect(rare(f), lessThanOrEqualTo(maxRare + 0.01), reason: id);
      }
    });

    test('夜の得意：夜の回だけはたらく（文にも「夜の探索で」）', () {
      for (final id in ['yomichiboshi', 'werewolf']) {
        for (var d = 0; d < 600; d++) {
          for (final f in IslandExploration.explore(
            date: 'd$d',
            steps: 10000,
            unlocked: const {'meadow', 'cape'},
            explorers: [
              IslandExplorer(
                id: 'a',
                name: 'a',
                speciesId: id,
                stage: GrowthStage.adult,
              ),
            ],
          )) {
            if (!f.abilityUsed) continue;
            expect(IslandTime.of('d$d', f.slot), IslandTime.night);
            expect(f.story, contains('夜の探索で、「'));
          }
        }
      }
    });
  });

  group('SQLite', () {
    late FakeHealthRepository health;
    late ProviderContainer c;
    GameStore store() => c.read(gameStoreProvider);

    setUp(() async {
      final clock = FakeClock(DateTime(2026, 12, 11, 9))..install();
      addTearDown(clock.uninstall);
      health = FakeHealthRepository(steps: 0);
      c = await createDbContainer(
        prefs: await preparePrefs({}),
        health: health,
        locations: await tempLocations(),
      );
      c.listen(stepProvider, (_, _) {});
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      await store().debugSetGrowth(GrowthStage.adult, 'genki');
    });

    test('データ層でも確かめる：公開前・未解放の種族のたまごは作らない', () async {
      expect(await store().adoptEgg('fairy', 'x'), isNull);
      await store().debugUnlockArea('forest');
      expect(await store().adoptEgg('fairy', 'x'), isNull, reason: '公開前');
      expect(
        await store().adoptEgg('koromichi', 'x', includeCandidates: true),
        isNull,
        reason: '川がまだ',
      );
      expect(await store().adoptEgg('no_such', 'x'), isNull);
      expect(store().snapshot.pets, hasLength(1));
      final id = await store().adoptEgg(
        'fairy',
        'フルル',
        includeCandidates: true,
      );
      expect(id, isNotNull);
      expect(store().snapshot.growth.speciesId, 'fairy');
      // 独立した種族として記録し、ゆめのすがたの記録は付かない
      expect(store().snapshot.discoveries, contains('species/fairy'));
      expect(store().snapshot.discoveries, isNot(contains('form/fairy')));
    });

    test('初期の種族は、これまでどおり最初から迎えられる', () async {
      expect(await store().adoptEgg('ashipo', 'てくた'), isNotNull);
    });
  });

  test('撮影用に印をかくすと、開発用データでも公開する種族だけで目標を数える（表示だけ）', () {
    DevSandbox.active.value = true;
    addTearDown(() => DevSandbox.active.value = false);
    final c = ProviderContainer(
      overrides: [
        discoveriesProvider.overrideWithValue(const {}),
        petsProvider.overrideWithValue(const []),
        islandProvider.overrideWithValue(const IslandState()),
        achievementsProvider.overrideWithValue(const []),
        streakProvider.overrideWithValue(StreakState()),
      ],
    );
    addTearDown(c.dispose);
    final released = {for (final s in SpeciesCatalog.released) s.id};
    expect(
      c.read(achievementFactsProvider).speciesPool.length,
      greaterThan(released.length),
    );
    c.read(hideDevMarksProvider.notifier).state = true;
    expect(c.read(achievementFactsProvider).speciesPool, released);
  });

  testWidgets('たまご選び：まだのエリアの種族は ？ だけ（名前・たまごの名前は出さない）', (tester) async {
    // 公開前の種族が出るのは開発用データだけ（報告書 103）
    DevSandbox.active.value = true;
    addTearDown(() => DevSandbox.active.value = false);
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const pet = PetGrowth(
      id: 'a',
      speciesId: 'sanpodori',
      name: 'ぴよすけ',
      stage: GrowthStage.adult,
      branch: 'genki',
      energy: 0,
      affinity: 0,
      stageSeen: GrowthStage.adult,
      isPartner: true,
      form: 'normal',
      createdAt: '2026-12-01',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          growthProvider.overrideWithValue(pet),
          petsProvider.overrideWithValue(const [pet]),
          islandProvider.overrideWithValue(
            const IslandState(unlocked: {'meadow', 'forest'}),
          ),
        ],
        child: const MaterialApp(home: EggSelectScreen()),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('egg-fairy')), findsOneWidget);
    expect(find.byKey(const Key('egg-locked-koromichi')), findsOneWidget);
    expect(find.text('石もようのたまご'), findsNothing);
    expect(find.text('ころみち'), findsNothing);
    await tester.tap(find.byKey(const Key('egg-locked-koromichi')));
    await tester.pump();
    expect(find.text('たまごを選んでね'), findsOneWidget);
  });
}
