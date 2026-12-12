// Phase 3 簡易版：あしあと島（探索ポイント・エリアの解放・霧・探索の計算）。
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  group('島の決まり（純粋な関数）', () {
    test('エリアの解放：暫定値 0・5万・15万・30万・60万・100万。開いたエリアは返さない', () {
      expect(IslandCatalog.areas.map((a) => a.points), [
        0,
        50000,
        150000,
        300000,
        600000,
        1000000,
      ]);
      expect(IslandRules.newlyUnlocked(49999, {'meadow'}), isEmpty);
      expect(IslandRules.newlyUnlocked(50000, {'meadow'}), ['forest']);
      expect(IslandRules.newlyUnlocked(320000, {'meadow', 'forest'}), [
        'river',
        'hill',
      ], reason: '一度に複数開くこともある（演出はまとめる）');
    });

    test('次の発見まで：残りのポイント。ぜんぶ開いたら null', () {
      const s = IslandState(points: 32600);
      expect(s.next!.id, 'forest');
      expect(s.toNext, 17400);
      expect(s.foundCount, 1);
      final all = IslandState(
        points: 0,
        unlocked: {for (final a in IslandCatalog.areas) a.id},
      );
      expect(all.next, isNull);
      expect(all.toNext, isNull);
    });

    test('住人のいる場所：好きな場所が開いていればそこ、まだなら草原', () {
      expect(IslandRules.homeArea('arukinoko', {'meadow'}), 'meadow');
      expect(IslandRules.homeArea('arukinoko', {'meadow', 'forest'}), 'forest');
      expect(IslandRules.homeArea('fairy', {'meadow', 'forest'}), 'forest');
      expect(IslandRules.homeArea('unknown', {'meadow', 'forest'}), 'meadow');
    });

    group('探索', () {
      List<IslandExplorer> team(int n) => [
        for (var i = 0; i < n; i++)
          IslandExplorer(
            id: 'p$i',
            name: 'p$i',
            speciesId: const ['sanpodori', 'ashipo', 'arukinoko'][i % 3],
            stage: GrowthStage.adult,
          ),
      ];
      List<ExplorationFind> run(
        int steps,
        int members, {
        String d = '2026-12-11',
      }) => IslandExploration.explore(
        date: d,
        steps: steps,
        unlocked: {'meadow', 'forest'},
        explorers: team(members),
      );

      test('回数は歩数だけで決まり上限あり：住人が増えても量は増えない', () {
        expect(run(1999, 3), isEmpty);
        expect(run(4000, 1), hasLength(2));
        expect(run(100000, 1), hasLength(5), reason: '1 日 5 回まで');
        expect(run(100000, 9), hasLength(5), reason: '9 体いても 5 回');
        int total(List<ExplorationFind> f) => f.fold(0, (n, x) => n + x.count);
        expect(total(run(100000, 9)), lessThanOrEqualTo(5 * 3));
      });

      test('同じ日は何度計算しても同じ（開き直しで増えない）', () {
        final a = run(10000, 3).map((f) => (f.areaId, f.materialId, f.count));
        final b = run(10000, 3).map((f) => (f.areaId, f.materialId, f.count));
        expect(a, b);
      });

      test('たまごは探索に出ない。開いていないエリアには行かない', () {
        final eggOnly = IslandExploration.explore(
          date: '2026-12-11',
          steps: 10000,
          unlocked: {'meadow'},
          explorers: const [
            IslandExplorer(
              id: 'e',
              name: 'e',
              speciesId: 'ashipo',
              stage: GrowthStage.egg,
            ),
          ],
        );
        expect(eggOnly, isEmpty);
        for (var d = 1; d <= 20; d++) {
          for (final f in run(10000, 3, d: '2026-12-$d')) {
            expect({'meadow', 'forest'}, contains(f.areaId));
          }
        }
      });

      // Phase 3-4 の指示（でこぼこが、なかよしより明らかに有利にならない）に合わせて
      // 「でこぼこは必ずめずらしい物」をやめた。言葉と結果が合うことを確かめる
      test('相性のイベント：なかよしは少し多く、でこぼこはハプニング（罰はない）', () {
        final events = [
          for (var d = 1; d <= 28; d++) ...run(10000, 3, d: '2026-11-$d'),
        ].where((f) => f.event != null).toList();
        expect(events, isNotEmpty);
        for (final f in events) {
          expect(f.count, greaterThanOrEqualTo(1), reason: '減らない');
          if (f.event!.contains('まよいこんだ先で')) {
            expect(f.rare, isTrue, reason: 'でこぼこの言葉どおり、めずらしい物');
          }
          expect(f.story, contains(f.event!), reason: 'できごとの文に入る');
        }
        final all = [
          for (var d = 1; d <= 28; d++) ...run(10000, 3, d: '2026-11-$d'),
        ];
        expect(events.length / all.length, lessThan(0.4), reason: 'イベントはときどき');
      });

      test('バランス：でこぼこの得は、なかよしより小さい（めずらしい物＝4 として比べる）', () {
        double value(List<String> species, double chance) {
          var v = 0.0;
          var n = 0;
          for (var d = 0; d < 400; d++) {
            final day =
                '2026-${(d % 12 + 1).toString().padLeft(2, '0')}-'
                '${(d % 28 + 1).toString().padLeft(2, '0')}#$d';
            for (final f in IslandExploration.explore(
              date: day,
              steps: 10000,
              unlocked: {'meadow', 'forest'},
              explorers: [
                for (var i = 0; i < species.length; i++)
                  IslandExplorer(
                    id: 'p$i',
                    name: 'p$i',
                    speciesId: species[i],
                    stage: GrowthStage.adult,
                  ),
              ],
              eventChance: chance,
            )) {
              v += f.count * (f.rare ? 4 : 1);
              n++;
            }
          }
          return v / n;
        }

        const naka = ['sanpodori', 'ashipo'];
        const deko = ['sanpodori', 'arukinoko'];
        final nakaGain = value(naka, 1) - value(naka, 0);
        final dekoGain = value(deko, 1) - value(deko, 0);
        // ignore: avoid_print
        print('event gain per run: nakayoshi=$nakaGain dekoboko=$dekoGain');
        expect(nakaGain, greaterThan(0));
        expect(dekoGain, greaterThan(0), reason: 'でこぼこでも損はしない');
        expect(dekoGain, lessThan(nakaGain), reason: 'でこぼこが有利すぎない');
      });
    });
  });

  group('SQLite：探索ポイントとエリア', () {
    late FakeClock clock;
    late FakeHealthRepository health;
    late SharedPreferences prefs;
    late StorageLocations loc;
    late ProviderContainer c;

    GameStore store() => c.read(gameStoreProvider);
    IslandState island() => store().snapshot.island;
    Future<HomeSyncResult> sync() =>
        c.read(gameActionsProvider).sync(SyncReason.launch);

    Future<void> launch([Map<String, Object>? values]) async {
      if (values != null) {
        prefs = await preparePrefs(values);
        loc = await tempLocations();
      } else {
        await closeDbContainer(c);
      }
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    setUp(() async {
      clock = FakeClock(DateTime(2026, 12, 9, 9))..install();
      addTearDown(clock.uninstall);
      health = FakeHealthRepository(steps: 0);
    });

    test('最初は草原だけ。歩いた分だけ増え、同期・再起動で二重にならない', () async {
      await launch({});
      expect(island().unlocked, {'meadow'});
      expect(island().points, 0);
      health.setSuccess(8000);
      await sync();
      await sync();
      await launch();
      await sync();
      expect(island().points, 8000);
      expect(island().toNext, 42000);
    });

    test('5 万で森が開く（演出はまだ）→ 見たら演出済み。開いたエリアは消えない', () async {
      await launch({});
      for (var d = 0; d < 5; d++) {
        health.setSuccess(10000);
        await sync();
        clock.nextDay();
        await store().reload();
      }
      health.setSuccess(0);
      await sync();
      expect(island().points, 50000);
      expect(island().unlocked, containsAll(['meadow', 'forest']));
      expect(island().unseen, ['forest']);
      await c.read(gameActionsProvider).markIslandSeen();
      expect(island().unseen, isEmpty);
      await launch();
      expect(island().unlocked, contains('forest'));
    });

    test('新しいたまご・パートナーの交代でも、島の探索は続く（ペットではなく島に付く）', () async {
      await launch({});
      final first = store().snapshot.growth.id;
      health.setSuccess(3000);
      await sync();
      await store().debugSetGrowth(GrowthStage.adult, 'genki');
      final egg = await store().adoptEgg('ashipo', 'てくた');
      expect(egg, isNotNull);
      expect(island().points, 3000);
      health.setSuccess(5000);
      await sync();
      expect(island().points, 5000, reason: '新しいパートナーの分も同じ島に');
      expect(await store().setPartner(first), isTrue);
      expect(island().points, 5000);
    });

    test('移行の補填・旧累計・開発用の歩数では開かない', () async {
      await launch({
        'onboarding_completed': true,
        'pet_data': jsonEncode({
          'id': 'pet_001',
          'name': 'もちこ',
          'exp': 14,
          'stage': 2,
        }),
        'lifetime_steps_total': 900000,
      });
      await sync();
      expect(store().snapshot.growth.energy, greaterThanOrEqualTo(900000));
      expect(island().points, 0, reason: '旧累計（legacy）は島には入れない');
      expect(island().unlocked, {'meadow'});
      await store().debugAddEnergy(100000);
      expect(island().points, 0, reason: '開発用（bonus）も入れない');
    });

    test('健康データを削除しても島は残り、今日の歩数を二重に数えない', () async {
      await launch({});
      health.setSuccess(6000);
      await sync();
      await store().eraseHealthData();
      await sync();
      expect(island().points, 6000);
    });

    test('データのリセットで最初の島に戻る', () async {
      await launch({});
      await store().debugAddIslandPoints(200000);
      expect(island().unlocked, hasLength(3));
      await store().resetGameData();
      expect(island().points, 0);
      expect(island().unlocked, {'meadow'});
    });

    test('開発用：エリアを開く・ぜんぶ開く・最初に戻す', () async {
      await launch({});
      await store().debugUnlockArea('cape');
      expect(island().unlocked, {'meadow', 'cape'});
      expect(island().unseen, ['cape']);
      await store().debugUnlockArea(null);
      expect(island().foundCount, 6);
      await store().debugResetIsland();
      expect(island().unlocked, {'meadow'});
    });
  });
}
