// Phase 4j：長期の達成記録・バッジ・称号（報告書 95）。
// 前からの記録・ごほうびを変えないこと・二重に付与しないこと・公開する種族の数と食い違わないこと。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/achievements/achievements.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/items/special_items.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/honor_provider.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/badge_collection_screen.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

AchievementFacts _facts({
  List<String> species = const [],
  Set<String>? pool,
  int streak = 0,
  int stars = 0,
  Set<String> discoveries = const {},
}) => AchievementFacts(
  speciesPool: pool,
  bestStreak: streak,
  discoveries: discoveries,
  pets: [
    for (final (i, s) in species.indexed)
      PetFact(
        speciesId: s,
        stage: GrowthStage.baby,
        affinity: 0,
        isPartner: i == 0,
        stars: stars,
      ),
  ],
);

Set<String> _pool(int n) => {for (final s in SpeciesCatalog.all.take(n)) s.id};

void main() {
  group('決まり', () {
    test('前からの 15 個は残っている。「ひかり到達」は前からの grow_light だけ（重ねない）', () {
      for (final id in [
        'hatch',
        'grow_child',
        'grow_adult',
        'grow_light',
        'dream_form',
        'affinity_30',
        'new_species',
        'streak_7',
        'materials_10',
        'residents_3',
        for (final a in IslandCatalog.areas)
          if (a.points > 0) 'area_${a.id}',
      ]) {
        expect(Achievements.byId(id), isNotNull, reason: id);
      }
      final light = _facts(discoveries: {'ashipo/light/kake'});
      final dark = _facts(discoveries: {'ashipo/adult/kake'});
      expect(Achievements.metIds(light).difference(Achievements.metIds(dark)), {
        'grow_light',
      });
    });

    test('長期の記録：14・30・50・100 日、住人 5・10、星 5 つ、素材ぜんぶ', () {
      for (final n in [14, 30, 50, 100]) {
        final a = Achievements.byId('streak_$n')!;
        expect(a.met(_facts(streak: n - 1)), isFalse);
        expect(a.met(_facts(streak: n)), isTrue);
      }
      for (final n in [5, 10]) {
        final a = Achievements.byId('residents_$n')!;
        expect(a.met(_facts(species: List.filled(n, 'ashipo'))), isFalse);
        expect(a.met(_facts(species: List.filled(n + 1, 'ashipo'))), isTrue);
      }
      final star = Achievements.byId('stars_5')!;
      expect(star.met(_facts(species: ['ashipo'], stars: 4)), isFalse);
      expect(star.met(_facts(species: ['ashipo'], stars: 5)), isTrue);
      final keys = [
        for (final m in IslandCatalog.materials)
          IslandCatalog.discoveryKey(m.id),
      ];
      final all = Achievements.byId('materials_all')!;
      expect(all.met(_facts(discoveries: keys.toSet())), isTrue);
      expect(
        all.met(
          // いまはない素材の記録が残っていても、数を合わせない
          _facts(discoveries: {...keys.skip(1), 'material:old_one'}),
        ),
        isFalse,
      );
    });

    test('ごほうびは一部だけ・本当にある特殊アイテム。称号は重ならない', () {
      final added = Achievements.all.where(
        (a) => RegExp(
          r'^(streak_(14|30|50|100)|residents_(5|10)|species_|stars_5|materials_all)',
        ).hasMatch(a.id),
      );
      expect(added.where((a) => a.reward == null), isNotEmpty);
      expect(added.where((a) => a.reward != null), isNotEmpty);
      for (final a in Achievements.all) {
        if (a.reward != null) {
          expect(SpecialItems.byId(a.reward!), isNotNull, reason: a.id);
        }
      }
      final honors = [
        for (final a in Achievements.all)
          if (a.honor != null) a.honor!,
      ];
      expect(honors.toSet().length, honors.length);
    });

    test('種族の目標は、公開する種族の数に合わせて出す（達成できない・同じ条件の目標は出さない）', () {
      Set<String> shown(int n) => {
        for (final a in Achievements.shown(_facts(pool: _pool(n)), const {}))
          if (a.id.startsWith('species_')) a.id,
      };
      expect(shown(2), isEmpty);
      expect(shown(3), {'species_3'}); // いまの公開の数
      expect(shown(4), {'species_3', 'species_all'});
      expect(shown(5), {'species_3', 'species_5'});
      expect(shown(11), {'species_3', 'species_5', 'species_all'});
      expect(SpeciesCatalog.released, hasLength(3));
    });

    test('全種族：数える種族だけで判定。達成ずみは、種族が増えても消えない', () {
      final eleven = [for (final s in SpeciesCatalog.all) s.id];
      expect(
        Achievements.metIds(_facts(species: eleven, pool: _pool(11))),
        contains('species_all'),
      );
      expect(
        Achievements.metIds(
          _facts(species: eleven.skip(1).toList(), pool: _pool(11)),
        ),
        isNot(contains('species_all')),
      );
      // 数えない種族（公開前）を迎えていても、数には入れない
      expect(
        Achievements.metIds(_facts(species: ['sanpodori', 'fairy', 'dwarf'])),
        isNot(contains('species_3')),
      );
      expect(
        Achievements.shown(_facts(pool: _pool(3)), {
          'species_all',
        }).map((a) => a.id),
        contains('species_all'),
      );
    });
  });

  group('SQLite', () {
    late SharedPreferences prefs;
    late ProviderContainer c;
    GameStore store() => c.read(gameStoreProvider);
    Set<String> done() => {for (final r in store().snapshot.achievements) r.id};
    int item(String id) => store().snapshot.specialItems[id] ?? 0;

    setUp(() async {
      final clock = FakeClock(DateTime(2026, 12, 11, 9))..install();
      addTearDown(clock.uninstall);
      prefs = await preparePrefs({});
      c = await createDbContainer(
        prefs: prefs,
        health: FakeHealthRepository(steps: 0),
        locations: await tempLocations(),
      );
      c.listen(stepProvider, (_, _) {});
      await c.read(gameActionsProvider).sync(SyncReason.launch);
    });

    test('前からのユーザー：最長の記録があれば 1 回だけ認定。何度書き込んでも二重にならない', () async {
      await store().debugSetBestStreak(100);
      expect(
        done(),
        containsAll([
          'streak_7',
          'streak_14',
          'streak_30',
          'streak_50',
          'streak_100',
        ]),
      );
      final before = Map.of(store().snapshot.specialItems);
      for (var i = 0; i < 5; i++) {
        await store().debugAddFood('kinomi');
        await c.read(gameActionsProvider).sync(SyncReason.manual);
      }
      expect(store().snapshot.specialItems, before);
      // 記録が下がっても、達成は消えない
      await store().debugSetBestStreak(0);
      expect(done(), contains('streak_100'));
      expect(store().snapshot.specialItems, before);
    });

    test('昔の（いまはない）達成の行がたくさんあっても、新しい達成を認定できる', () async {
      await (store() as DbGameStore).db.write('old', (w) async {
        for (var i = 0; i < Achievements.all.length + 5; i++) {
          await w.txn.insert('achievements', {
            'id': 'old_$i',
            'achieved_at': '2026-01-01',
          });
        }
      });
      await store().debugSetBestStreak(14);
      expect(done(), contains('streak_14'));
      expect(item('souvenir_bag'), 1);
    });

    test('ふだんのデータでは、公開前の種族の数で「全種族」を認定しない', () async {
      for (final s in SpeciesCatalog.all) {
        await store().debugAddResident(s.id);
      }
      expect(done(), contains('species_3'));
      expect(done(), isNot(contains('species_5')));
      expect(done(), isNot(contains('species_all')));
    });

    test('称号：達成したものだけ出る。選んだ値は残り、データが消えたら出さない', () async {
      await c.read(honorIdProvider.notifier).select('streak_14');
      expect(c.read(honorProvider), isNull, reason: 'まだ達成していない');
      await store().debugSetBestStreak(14);
      expect(c.read(honorProvider)?.honor, 'あしあとの旅人');
      expect(prefs.getString('selected_honor'), 'streak_14');
      await c.read(honorIdProvider.notifier).select(null);
      expect(c.read(honorProvider), isNull);
      expect(prefs.getString('selected_honor'), isNull);
    });
  });

  test('開発用データ（候補も数える）：11 種族で「全種族」まで認定', () async {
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
    final s = await DbGameStore.open(db, devData: true);
    for (final sp in SpeciesCatalog.all) {
      await s.debugAddResident(sp.id);
    }
    expect(
      s.snapshot.achievements.map((r) => r.id),
      containsAll(['species_3', 'species_5', 'species_all', 'residents_10']),
    );
  });

  testWidgets('バッジ・称号の画面：まだの秘密の名前を出さない・小さい画面と文字 2 倍でもはみ出さない', (tester) async {
    tester.view.physicalSize = const Size(320, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await preparePrefs({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          achievementsProvider.overrideWithValue(const [
            AchievementRecord(id: 'streak_7', achievedAt: '2026-12-11'),
          ]),
          achievementFactsProvider.overrideWithValue(const AchievementFacts()),
        ],
        child: MaterialApp(
          builder: (c, w) => MediaQuery(
            data: MediaQuery.of(
              c,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: w!,
          ),
          home: const BadgeCollectionScreen(),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('おさんぽ好き'), findsOneWidget);
    for (final a in IslandCatalog.areas.where((a) => a.points > 0)) {
      expect(find.textContaining(a.name), findsNothing, reason: a.id);
    }
    expect(find.textContaining('島の探検家'), findsNothing);
    await tester.tap(find.byKey(const Key('honor-streak_7')));
    await tester.pump();
    expect(prefs.getString('selected_honor'), 'streak_7');
  });
}
