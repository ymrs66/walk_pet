// 育てやすくしたアップデート（報告書 150）：前のしきい値で遊んでいた人のデータ
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/growth_ops.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/idle_talk.dart';
import 'package:walk_pet/domain/pets/mood.dart';
import 'package:walk_pet/domain/pets/pet_lines.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/evolution_overlay.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

PetGrowth _pet(GrowthStage stage, int energy) => PetGrowth(
  id: 'a',
  speciesId: 'sanpodori',
  name: 'ぴよ',
  stage: stage,
  branch: null,
  energy: energy,
  affinity: 0,
  stageSeen: GrowthStage.egg,
  isPartner: true,
  form: 'normal',
  createdAt: '',
);

void main() {
  group('SQLite', () {
    late FakeClock clock;
    late FakeHealthRepository health;
    late SharedPreferences prefs;
    late ProviderContainer c;
    late StorageLocations loc;

    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
    PetGrowth growth() => store().snapshot.growth;
    bool canAdopt() => GrowthRules.canAdoptEgg([
      for (final p in store().snapshot.pets) p.stage,
    ]);

    Future<void> sync() => c.read(gameActionsProvider).sync(SyncReason.launch);

    Future<void> launch() async {
      await closeDbContainer(c);
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    /// 前の版が保存していた形（段階は前のしきい値のまま）にして、開き直す
    Future<void> updateFrom(
      GrowthStage stage,
      int energy, {
      String? branch,
      String species = 'sanpodori',
    }) async {
      await store().db.write('old', (w) async {
        await w.txn.update('pets', {
          'species_id': species,
          'growth_stage': stage.name,
          'stage_seen': stage.name,
          'branch': branch,
          'energy': energy,
          'affinity': 12,
        });
      });
      await launch();
    }

    setUp(() async {
      clock = FakeClock(DateTime(2026, 12, 10, 9))..install();
      health = FakeHealthRepository(steps: 0);
      loc = await tempLocations();
      prefs = await preparePrefs({});
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    });

    tearDown(() => clock.uninstall());

    test('足りている子は開いたときに進み、演出も出る。エネルギー・なかよし度・種族は変わらない', () async {
      for (final (species, before, energy, after) in [
        ('sanpodori', GrowthStage.egg, 999, GrowthStage.egg),
        ('sanpodori', GrowthStage.egg, 1000, GrowthStage.baby),
        ('sanpodori', GrowthStage.baby, 4999, GrowthStage.baby),
        ('sanpodori', GrowthStage.baby, 5000, GrowthStage.child),
        ('sanpodori', GrowthStage.baby, 29999, GrowthStage.child),
        ('ashipo', GrowthStage.baby, 5999, GrowthStage.baby),
        ('ashipo', GrowthStage.baby, 6000, GrowthStage.child),
        ('arukinoko', GrowthStage.baby, 6999, GrowthStage.baby),
        ('arukinoko', GrowthStage.baby, 7000, GrowthStage.child),
        ('pokke', GrowthStage.baby, 29999, GrowthStage.baby),
      ]) {
        await updateFrom(before, energy, species: species);
        final g = growth();
        expect(g.stage, after, reason: '$species $energy');
        expect(
          (g.energy, g.affinity, g.speciesId, g.evolutionPending),
          (energy, 12, species, before != after),
        );
        if (after != GrowthStage.egg) expect(g.satietyAt, isNotNull);
      }
    });

    test('すがたは自分で選ぶまで決まらない。選んだ子・おとな・ひかりは、何も変わらない', () async {
      await updateFrom(GrowthStage.child, 119999);
      expect((growth().stage, growth().branch), (GrowthStage.child, null));
      expect(growth().branchPending, isTrue);
      for (final (stage, energy, branch) in [
        (GrowthStage.adult, 120000, 'genki'),
        (GrowthStage.adult, 299999, 'tabi'),
        (GrowthStage.light, 300000, 'tabi'),
        (GrowthStage.light, 450000, 'genki'),
      ]) {
        await updateFrom(stage, energy, branch: branch);
        final g = growth();
        expect((g.stage, g.branch, g.energy), (stage, branch, energy));
        expect(g.evolutionPending, isFalse);
      }
    });

    test('何度開いても同じ。歩数・探索ポイント・食材・連続記録・ごほうびは動かない', () async {
      health.setSuccess(3500);
      await sync();
      await updateFrom(GrowthStage.baby, 8000);
      expect(growth().stage, GrowthStage.child);
      await sync(); // 「こども」の達成のごほうび（1 回だけ）
      final s = store().snapshot;
      final items = {for (final e in s.specialItems.entries) e.key: e.value};
      for (var i = 0; i < 3; i++) {
        await launch();
        await sync();
      }
      final t = store().snapshot;
      expect(t.growth.energy, 8000, reason: '今日の歩数はもう反映ずみ');
      expect((t.totalSteps, t.island.points), (s.totalSteps, s.island.points));
      expect(t.totalSteps, 3500);
      expect(t.specialItems, items);
      expect(t.streak.currentStreak, s.streak.currentStreak);
      expect(
        (await store().db.read(
          (x) => x.query('pets', where: 'growth_stage IS NOT NULL'),
        )).value.any(GrowthOps.needsSettle),
        isFalse,
      );
    });

    test('初めての日に 2 万歩：こどもで止まり、選んでおとな。次のたまごを迎えられる', () async {
      health.setSuccess(20000);
      await sync();
      final g = growth();
      expect(
        (g.stage, g.stageSeen, g.energy),
        (GrowthStage.child, GrowthStage.egg, 20000),
      );
      expect(canAdopt(), isFalse);
      expect(await store().chooseBranch(g.id, 'tabi'), isTrue);
      expect(growth().stage, GrowthStage.adult);
      expect(canAdopt(), isTrue);
    });
  });

  testWidgets('一度に 2 段階育ったら、1 段階ずつ見せる（順番も音も）', (tester) async {
    final steps = <GrowthStage>[];
    var done = false;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                await showEvolution(
                  context,
                  pet: _pet(GrowthStage.child, 6000),
                  from: GrowthStage.egg,
                  onStep: steps.add,
                );
                done = true;
              },
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    Future<void> finish(String says, {required String not}) async {
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining(says), findsOneWidget);
      expect(find.textContaining(not), findsNothing);
      await tester.tapAt(const Offset(400, 300));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pump();
    expect(steps, [GrowthStage.egg]);
    // かえったときは「うまれたよ」、そのあとの成長は「進化した」（Ver.2.1）
    await finish('ぴよが うまれたよ！', not: '進化した');
    expect(steps, [GrowthStage.egg, GrowthStage.baby]);
    expect(done, isFalse);
    await finish('進化した！', not: 'うまれたよ');
    expect(done, isTrue);
    expect(tester.takeException(), isNull);
  });

  test('もうすぐのことばは、困っているときのことばより後', () {
    String say(GrowthStage stage, int energy, [PetMood m = PetMood.normal]) =>
        PetLines.forPet(
          _pet(stage, energy),
          mood: m,
          branchPending: false,
          hasSouvenir: false,
        );
    expect(IdleLines.nearGrowth, contains(say(GrowthStage.child, 17000)));
    expect(IdleLines.nearHatch, contains(say(GrowthStage.egg, 900)));
    expect(
      PetLines.hungry,
      contains(say(GrowthStage.child, 17000, PetMood.hungry)),
    );
    expect(IdleLines.nearGrowth, isNot(contains(say(GrowthStage.child, 9000))));
  });
}
