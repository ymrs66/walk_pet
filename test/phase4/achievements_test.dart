// Phase 4f：ちいさな目標・達成記録と、特殊アイテムの無料獲得（報告書 88）。
// 同じ達成で二重にアイテムをもらわないこと・前からのユーザーも 1 回だけ認定されること。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/achievements/achievements.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/items/special_items.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  group('決まり（純粋な関数）', () {
    test('ID は重ならない。ごほうびは指示どおりで、どれも本当にある特殊アイテム', () {
      final ids = Achievements.all.map((a) => a.id).toList();
      expect(ids.toSet().length, ids.length);
      final reward = {for (final a in Achievements.all) a.id: a.reward};
      expect(reward['hatch'], 'boost_shoes', reason: '初めてベビー');
      expect(reward['grow_child'], 'friendship_berry', reason: '初めてこども');
      expect(reward['grow_adult'], 'magic_compass', reason: '初めておとな');
      expect(reward['dream_form'], 'dream_bell', reason: '初めてゆめのすがた');
      expect(reward['streak_7'], 'boost_shoes', reason: '7 日連続');
      for (final a in IslandCatalog.areas.where((a) => a.points > 0)) {
        expect(reward['area_${a.id}'], 'souvenir_bag', reason: a.id);
      }
      for (final r in reward.values.whereType<String>()) {
        expect(SpecialItems.byId(r), isNotNull, reason: r);
      }
      for (final id in [
        'grow_light',
        'affinity_30',
        'new_species',
        'materials_10',
        'residents_3',
      ]) {
        expect(Achievements.byId(id), isNotNull, reason: id);
      }
    });

    test('判定は図鑑の記録からもできる（いまの子がちがっても、前に育てた段階は数える）', () {
      const f = AchievementFacts(
        discoveries: {'ashipo/adult/base', 'form/dream', 'material:shell'},
        pets: [
          PetFact(
            speciesId: 'sanpodori',
            stage: GrowthStage.egg,
            affinity: 0,
            isPartner: true,
          ),
        ],
      );
      final met = Achievements.metIds(f);
      expect(met, containsAll(['hatch', 'grow_child', 'grow_adult']));
      expect(met, contains('dream_form'));
      expect(met, isNot(contains('grow_light')));
      expect(met, isNot(contains('materials_10')));
      expect(f.materialKinds, 1);
    });

    test('数で測れる目標は進み具合を出す（目標を超えない）', () {
      final f = AchievementFacts(
        pets: [
          for (final (i, sp) in [
            'sanpodori',
            'ashipo',
            'ashipo',
            'arukinoko',
          ].indexed)
            PetFact(
              speciesId: sp,
              stage: GrowthStage.baby,
              affinity: i == 0 ? 45 : 3,
              isPartner: i == 0,
            ),
        ],
        bestStreak: 4,
      );
      expect(Achievements.byId('residents_3')!.progress!(f), (3, 3));
      expect(Achievements.byId('residents_3')!.met(f), isTrue);
      expect(Achievements.byId('affinity_30')!.met(f), isTrue);
      expect(Achievements.byId('streak_7')!.progress!(f), (4, 7));
      expect(Achievements.byId('new_species')!.progress!(f), (2, 2));
    });

    test('特別な発見：同じ回は何度計算しても同じ。確率はおおよそ 2%', () {
      expect(
        IslandGift.roll('2026-12-11', 3),
        IslandGift.roll('2026-12-11', 3),
      );
      var n = 0;
      for (var d = 1; d <= 400; d++) {
        for (var s = 0; s < 5; s++) {
          if (IslandGift.roll('2027-${d ~/ 28 + 1}-${d % 28}', s) != null) n++;
        }
      }
      expect(n / 2000, inInclusiveRange(0.01, 0.03));
      expect(IslandGift.roll('x', 0, chance: 1), 'lucky_clover');
      expect(IslandGift.roll('x', 0, chance: 0), isNull);
    });
  });

  group('SQLite', () {
    late FakeClock clock;
    late FakeHealthRepository health;
    late SharedPreferences prefs;
    late StorageLocations loc;
    late ProviderContainer c;

    GameStore store() => c.read(gameStoreProvider);
    GameSnapshot snap() => store().snapshot;
    Set<String> done() => {for (final r in snap().achievements) r.id};
    int item(String id) => snap().specialItems[id] ?? 0;
    Future<void> sync() => c.read(gameActionsProvider).sync(SyncReason.launch);

    Future<void> launch([bool fresh = false]) async {
      if (fresh) {
        prefs = await preparePrefs({});
        loc = await tempLocations();
      } else {
        await closeDbContainer(c);
      }
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    Future<void> walk(int steps) async {
      health.setSuccess(steps);
      await sync();
    }

    setUp(() async {
      clock = FakeClock(DateTime(2026, 12, 11, 9))..install();
      addTearDown(clock.uninstall);
      health = FakeHealthRepository(steps: 0);
      await launch(true);
      await sync();
    });

    test('たまごがかえる → 「はじめての ふ化」でシューズ 1 つ。再同期・再起動・次の日でも二重にならない', () async {
      expect(done(), isNot(contains('hatch')));
      expect(item('boost_shoes'), 0);
      await walk(5000);
      expect(snap().growth.stage, GrowthStage.baby);
      expect(done(), contains('hatch'));
      expect(item('boost_shoes'), 1);
      final rec = snap().achievements.firstWhere((r) => r.id == 'hatch');
      expect(rec.reward, 'boost_shoes');
      expect(rec.seen, isFalse, reason: 'まだ知らせていない');

      await walk(5000);
      await sync();
      await launch();
      await sync();
      clock.nextDay();
      await walk(100);
      expect(item('boost_shoes'), 1, reason: '同じ達成で二重にもらわない');
      expect(snap().achievements.where((r) => r.id == 'hatch').length, 1);

      await c.read(gameActionsProvider).markAchievementsSeen();
      expect(snap().achievements.every((r) => r.seen), isTrue);
      await launch();
      expect(snap().achievements.every((r) => r.seen), isTrue);
    });

    test('ベビー → こども → おとな：シューズ・なかよしの実・コンパスを 1 つずつ', () async {
      await store().debugSetGrowth(GrowthStage.adult, null);
      expect(done(), containsAll(['hatch', 'grow_child', 'grow_adult']));
      expect(done(), isNot(contains('grow_light')));
      expect(item('boost_shoes'), 1);
      expect(item('friendship_berry'), 1);
      expect(item('magic_compass'), 1);
      // 段階を戻して、また上げても増えない
      await store().debugSetGrowth(GrowthStage.baby, null);
      await store().debugSetGrowth(GrowthStage.adult, null);
      expect(item('boost_shoes'), 1);
      expect(item('magic_compass'), 1);
      await store().debugSetGrowth(GrowthStage.light, null);
      expect(done(), contains('grow_light'));
    });

    test('前からのユーザー：すでに満たしている条件は、最初の書き込みで 1 回だけ認定される', () async {
      // 記録のない状態（Phase 4f より前の版のデータ）を作る：
      // おとなまで育て、エリアを開いたあとで達成記録を消すと、次の書き込みで認定し直される
      await store().debugSetGrowth(GrowthStage.adult, null);
      await store().debugUnlockArea('forest');
      final before = Map.of(snap().specialItems);
      final met = Achievements.metIds(AchievementOpsFacts.of(snap()));
      await store().debugResetAchievements();
      expect(done(), met, reason: 'いま満たしている分は全部、1 回で認定');
      // ごほうびは 1 回分だけ（消す前の分＋1 回分）
      final rewards = <String, int>{};
      for (final id in met) {
        final r = Achievements.byId(id)!.reward;
        if (r != null) rewards[r] = (rewards[r] ?? 0) + 1;
      }
      for (final e in rewards.entries) {
        expect(item(e.key), (before[e.key] ?? 0) + e.value, reason: e.key);
      }
      final after = Map.of(snap().specialItems);
      await sync();
      await launch();
      await sync();
      expect(snap().specialItems, after, reason: 'そのあと何度書いても増えない');
    });

    test('島：エリアの発見でおみやげバッグ。住人 3 匹・なかよし度 30 も認定', () async {
      await store().debugUnlockArea('forest');
      expect(done(), contains('area_forest'));
      expect(item('souvenir_bag'), 1);
      await store().debugUnlockArea('river');
      expect(item('souvenir_bag'), 2, reason: 'エリアごとに 1 つ');

      expect(done(), isNot(contains('residents_3')));
      for (final sp in ['sanpodori', 'ashipo', 'arukinoko']) {
        await store().debugAddResident(sp);
      }
      expect(done(), containsAll(['residents_3', 'new_species']));

      expect(done(), isNot(contains('affinity_30')));
      await store().debugSetAffinity(30);
      expect(done(), contains('affinity_30'));
    });

    test('特別な発見：受け取るときにクローバーを 1 回だけ足す。受け取りをくり返しても増えない', () async {
      await store().debugSetGrowth(GrowthStage.baby, null);
      final n0 = item('lucky_clover');
      final made = await store().debugExploreDays(1, 2000, gifts: true);
      expect(made, greaterThan(0));
      expect(item('lucky_clover'), n0, reason: 'まだ受け取っていない');
      final claim = await c.read(gameActionsProvider).claimIslandFinds();
      expect(claim.specialItems['lucky_clover'], made);
      expect(item('lucky_clover'), n0 + made);
      final again = await c.read(gameActionsProvider).claimIslandFinds();
      expect(again.isEmpty, isTrue);
      await launch();
      expect(item('lucky_clover'), n0 + made);
    });

    test('ふだんの探索では、特別な発見はめったに起きない（前の回の結果は変えない）', () async {
      await store().debugSetGrowth(GrowthStage.baby, null);
      await store().debugExploreDays(1, 2000);
      final finds = snap().islandFinds;
      expect(finds, isNotEmpty);
      final claim = await c.read(gameActionsProvider).claimIslandFinds();
      // 2026-12-11 の回は抽選に当たらない（日付と回から決まる）
      final expected = {
        for (final f in finds)
          if (IslandGift.roll(f.date, f.slot) != null) f.slot,
      };
      expect(
        claim.specialItems.values.fold(0, (a, b) => a + b),
        expected.length,
      );
    });
  });
}

/// テスト用：スナップショットから判定用のデータを作る（画面の achievementFactsProvider と同じ）
extension AchievementOpsFacts on AchievementFacts {
  static AchievementFacts of(GameSnapshot s) => AchievementFacts(
    discoveries: s.discoveries,
    pets: [
      for (final p in s.pets)
        PetFact(
          speciesId: p.speciesId,
          stage: p.stage,
          affinity: p.affinity,
          isPartner: p.isPartner,
        ),
    ],
    unlockedAreas: s.island.unlocked,
    bestStreak: s.streak.bestStreak,
  );
}
