// Phase 4e：キャラクターの性格・なでたときの反応（報告書 87）。
// 1 日 3 回の加算はそのまま。なですぎの反応は性格で変わり、一部の性格だけ 1 日 1 回 −1（0 未満にならない）。
// 再起動・パートナー交代でも下がる上限は戻らない。成長段階・育成エネルギーは変えない。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  group('マスターデータ・決まり（純粋な関数）', () {
    test('初期 3 種族の性格は指示どおり。全種族に性格がある', () {
      expect(Personalities.of('sanpodori'), Personality.friendly);
      expect(Personalities.of('ashipo'), Personality.clingy);
      expect(Personalities.of('arukinoko'), Personality.easygoing);
      for (final s in SpeciesCatalog.all) {
        expect(Personalities.bySpecies.containsKey(s.id), isTrue, reason: s.id);
      }
      for (final p in Personality.values) {
        final prof = Personalities.profile(p);
        expect(prof.base.length, Closeness.values.length, reason: p.name);
        expect(prof.tolerance.length, Closeness.values.length, reason: p.name);
      }
    });

    test('どの性格も、続けて 3 回までは困らない（1 日 3 回の加算をじゃましない）', () {
      for (final p in Personality.values) {
        for (final c in Closeness.values) {
          expect(PatRules.tolerance(p, c), greaterThanOrEqualTo(3));
          for (var n = 1; n <= 3; n++) {
            final o = PatRules.react(
              personality: p,
              affinity: Affinity.levels[c.index],
              streak: n,
              touchesToday: n - 1,
              sulkedToday: false,
            );
            // Phase 4f：警戒心が強い子は「出会ったばかり」のあいだ、なでても増えない（仕様の追加）
            final noGain = c.index < Personalities.profile(p).gainFrom.index;
            expect(o.gained, !noGain, reason: '${p.name} ${c.name} #$n');
            expect(
              o.reaction.negative,
              isFalse,
              reason: '${p.name} ${c.name} #$n',
            );
          }
        }
      }
    });

    test('なかよしの段階はハートで決まる', () {
      expect(Closeness.of(0), Closeness.stranger);
      expect(Closeness.of(5), Closeness.warming);
      expect(Closeness.of(15), Closeness.warming);
      expect(Closeness.of(30), Closeness.friend);
      expect(Closeness.of(60), Closeness.friend);
      expect(Closeness.of(100), Closeness.bestFriend);
    });

    PatReaction first(Personality p, int affinity) => PatRules.react(
      personality: p,
      affinity: affinity,
      streak: 1,
      touchesToday: 0,
      sulkedToday: false,
    ).reaction;

    test('出会ったばかりの反応は種族（性格）で違う。なかよしになると喜ぶ', () {
      final stranger = {for (final p in Personality.values) first(p, 0)};
      expect(stranger.length, greaterThanOrEqualTo(3), reason: '全種族が同じ反応にならない');
      expect(first(Personality.wary, 0), PatReaction.wary);
      expect(
        first(Personality.wary, 5),
        PatReaction.shy,
        reason: '少し慣れた：戸惑いながら受け入れる',
      );
      expect(first(Personality.wary, 30), PatReaction.happy);
      expect(first(Personality.wary, 100), PatReaction.delighted);
      expect(first(Personality.friendly, 0), PatReaction.happy);
      expect(first(Personality.clingy, 100), PatReaction.delighted);
    });

    int troubledAt(Personality p, int affinity) {
      for (var n = 1; n < 50; n++) {
        final o = PatRules.react(
          personality: p,
          affinity: affinity,
          streak: n,
          touchesToday: 3,
          sulkedToday: false,
        );
        if (o.reaction.negative) return n;
      }
      return 999;
    }

    test('なですぎ：甘えん坊は長く喜ぶ・マイペースは一定回数で困る・警戒心が強いは早めに嫌がる', () {
      for (final a in [0, 30]) {
        expect(
          troubledAt(Personality.clingy, a),
          greaterThan(troubledAt(Personality.easygoing, a)),
        );
        expect(
          troubledAt(Personality.wary, a),
          lessThanOrEqualTo(troubledAt(Personality.friendly, a)),
        );
      }
      // Phase 4f の指示で、マイペースは 4 回目で「軽く嫌がる」（4e では 5 回目で困る）
      expect(troubledAt(Personality.easygoing, 0), 4);
      expect(troubledAt(Personality.easygoing, 100), 4, reason: '一定回数');
    });

    test('嫌がっているのに続けると、一部の性格だけ怒る。困る前に怒らない', () {
      PatReaction at(Personality p, int n) => PatRules.react(
        personality: p,
        affinity: 0,
        streak: n,
        touchesToday: 3,
        sulkedToday: false,
      ).reaction;
      // 警戒心が強い：3 回まで平気 → 4・5 回目は困る → 6 回目で怒る
      expect(at(Personality.wary, 4), PatReaction.troubled);
      expect(at(Personality.wary, 5), PatReaction.troubled);
      expect(at(Personality.wary, 6), PatReaction.angry);
      // Phase 4f：マイペース（あるきのこ）は怒る側に移った
      for (final p in [
        Personality.friendly,
        Personality.clingy,
        Personality.shy,
      ]) {
        expect(at(p, 40), PatReaction.troubled, reason: '${p.name} は怒らない');
      }
    });

    test('なかよし度が下がるのは、怒る性格が怒ったときだけ。1 日 1 回・0 のときは下がらない', () {
      PatOutcome o({
        Personality p = Personality.wary,
        int affinity = 10,
        int streak = 6,
        bool sulked = false,
      }) => PatRules.react(
        personality: p,
        affinity: affinity,
        streak: streak,
        touchesToday: 3,
        sulkedToday: sulked,
      );
      expect(o().sulked, isTrue);
      expect(o().line, contains('−1'), reason: '下がったことが分かる');
      expect(
        o(streak: 5).sulked,
        isFalse,
        reason: '困っている段階では下がらない（先に表情・セリフで分かる）',
      );
      expect(o(sulked: true).sulked, isFalse, reason: '1 日 1 回まで');
      expect(o(affinity: 0).sulked, isFalse, reason: '0 未満にはしない');
      expect(o(p: Personality.friendly, streak: 40).sulked, isFalse);
      expect(o().gained, isFalse);
    });

    test('あるきのこ（マイペース）：1〜3 平気・4 軽く嫌がる・5〜6 困る・7 怒って −1・以降は下がらない', () {
      final seen = <PatReaction>[];
      var sulked = false;
      var downs = 0;
      for (var n = 1; n <= 10; n++) {
        final o = PatRules.react(
          personality: Personalities.of('arukinoko'),
          affinity: 10,
          streak: n,
          touchesToday: 3,
          sulkedToday: sulked,
        );
        seen.add(o.reaction);
        if (o.sulked) {
          downs++;
          sulked = true;
          expect(n, 7);
        }
      }
      expect(seen.take(3).every((r) => !r.negative), isTrue);
      expect(seen[3], PatReaction.reluctant);
      expect(seen[4], PatReaction.troubled);
      expect(seen[5], PatReaction.troubled);
      expect(seen[6], PatReaction.angry);
      expect(downs, 1);
    });

    test('警戒心が強い子：出会ったばかりは なでても増えない。少し慣れたら増える。初期 3 種族は最初から増える', () {
      PatOutcome o(Personality p, int affinity) => PatRules.react(
        personality: p,
        affinity: affinity,
        streak: 1,
        touchesToday: 0,
        sulkedToday: false,
      );
      expect(o(Personality.wary, 0).gained, isFalse);
      expect(
        o(Personality.wary, 0).reaction.negative,
        isFalse,
        reason: '嫌がってはいない',
      );
      expect(o(Personality.wary, 5).gained, isTrue);
      for (final id in ['sanpodori', 'ashipo', 'arukinoko']) {
        expect(o(Personalities.of(id), 0).gained, isTrue, reason: id);
      }
    });

    test('時間をあけると続けて数えない（機嫌がなおる）', () {
      final t0 = DateTime(2026, 12, 11, 9);
      expect(PatRules.nextStreak(5, t0, t0.add(const Duration(seconds: 5))), 6);
      expect(PatRules.nextStreak(5, t0, t0.add(PatRules.calmAfter)), 1);
      expect(PatRules.nextStreak(5, null, t0), 1);
      final back = PatRules.react(
        personality: Personality.wary,
        affinity: 30,
        streak: 1,
        prevStreak: 7,
        wasReset: true,
        touchesToday: 3,
        sulkedToday: true,
      );
      expect(back.recovered, isTrue);
      expect(back.reaction.negative, isFalse);
    });

    test('たまごは怒らない。困るのは、上限のあとも続けてなでたときだけ（Ver.2.1）', () {
      final o = PatRules.react(
        personality: Personality.wary,
        affinity: 10,
        streak: 30,
        touchesToday: 2,
        sulkedToday: false,
        egg: true,
      );
      expect(o.reaction.negative, isFalse);
      expect(o.sulked, isFalse);
      // 上限のあとの細かい決まりは test/ver2_1/egg_care_test.dart
      final t = PatRules.react(
        personality: Personality.wary,
        affinity: 10,
        streak: 30,
        touchesToday: 3,
        sulkedToday: false,
        egg: true,
      );
      expect(t.reaction, PatReaction.troubled);
      expect(t.reaction, isNot(PatReaction.angry));
    });

    test('表情 ID は素材の命名どおり。画像がないときの代わりの表情', () {
      for (final x in [
        PetExpression.normal,
        PetExpression.happy,
        PetExpression.delighted,
        PetExpression.troubled,
        PetExpression.angry,
        PetExpression.shy,
        PetExpression.smile,
        PetExpression.sulky,
      ]) {
        expect(
          PetAssetCatalog.fileName('sanpodori', GrowthStage.baby, null, x),
          'sanpodori__baby__base__${x.name}.webp',
        );
      }
      expect(PetExpression.delighted.fallbacks, [PetExpression.happy]);
      expect(PetExpression.troubled.fallbacks, [PetExpression.hungry]);
      // 怒り顔の絵がない子は、ふつうの顔（笑った口）ではなく困り顔
      expect(PetExpression.angry.fallbacks.first, PetExpression.troubled);
      expect(PetExpression.hungry.fallbacks, [PetExpression.troubled]);
      expect(PetExpression.smile.fallbacks, [PetExpression.happy]);
      // 不満の絵がなければ困り顔。怒り顔（より強い気持ち）にはしない
      expect(PetExpression.sulky.fallbacks.first, PetExpression.troubled);
      expect(
        PetExpression.sulky.fallbacks,
        isNot(contains(PetExpression.angry)),
      );
      expect(PatReaction.reluctant.expression, PetExpression.troubled);
      expect(PatReaction.angry.expression, PetExpression.angry);
      expect(PatReaction.troubled.expression, PetExpression.troubled);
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
    PetGrowth growth() => snap().growth;
    PetGrowth pet(String id) => snap().pets.firstWhere((p) => p.id == id);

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

    Future<List<PatOutcome>> patN(
      int n, {
      String? id,
      Personality? p,
      Duration gap = const Duration(seconds: 2),
    }) async {
      final out = <PatOutcome>[];
      for (var i = 0; i < n; i++) {
        out.add((await store().pat(id, personality: p))!);
        clock.advance(gap);
      }
      return out;
    }

    setUp(() async {
      clock = FakeClock(DateTime(2026, 12, 11, 9))..install();
      addTearDown(clock.uninstall);
      health = FakeHealthRepository(steps: 0);
      await launch(true);
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      // 生まれたての子（たまごは困らない・怒らないので）
      await store().debugSetGrowth(GrowthStage.baby, null);
    });

    test('1 日 3 回までなかよし度 +1 はそのまま。なで続けると困るが、さんぽどりは下がらない', () async {
      final e0 = growth().energy;
      final out = await patN(12);
      expect(out.where((o) => o.gained).length, 3);
      expect(growth().affinity, 3);
      expect(out.any((o) => o.reaction == PatReaction.troubled), isTrue);
      expect(out.any((o) => o.sulked), isFalse);
      expect(growth().energy, e0, reason: '育成エネルギーは変えない');
      expect(growth().patStreak, 12);
    });

    test('警戒心が強い子：困る → 怒る → 1 日 1 回だけ −1。再起動・パートナー交代でも上限は戻らない', () async {
      final id = growth().id;
      await store().debugSetAffinity(10);
      final stage = growth().stage;
      final out = await patN(8, p: Personality.wary);
      // 3 回 +1（10→13）→ 困る → 怒って −1（13→12）
      expect(out.take(3).every((o) => o.gained), isTrue);
      final firstAngry = out.indexWhere((o) => o.reaction == PatReaction.angry);
      expect(firstAngry, greaterThan(0));
      expect(
        out
            .sublist(0, firstAngry)
            .any((o) => o.reaction == PatReaction.troubled),
        isTrue,
        reason: '下がる前に、困った表情・セリフで分かる',
      );
      expect(out.where((o) => o.sulked).length, 1);
      expect(growth().affinity, 12);
      expect(growth().sulkedToday, isTrue);
      expect(growth().stage, stage, reason: '成長段階は変えない');

      // 再起動しても、きょうはもう下がらない
      await launch();
      await patN(10, p: Personality.wary);
      expect(pet(id).affinity, 12);

      // パートナーを替えて戻しても同じ
      await store().debugAddResident('ashipo');
      final other = snap().pets.firstWhere((p) => p.id != id).id;
      await c.read(gameActionsProvider).setPartner(other);
      await patN(10, id: id, p: Personality.wary);
      expect(pet(id).affinity, 12);
      await c.read(gameActionsProvider).setPartner(id);

      // 次の日はまた 1 回だけ下がりうる（なかよし度はふつうに増える）
      clock.nextDay();
      await store().reload();
      final next = await patN(8, p: Personality.wary);
      expect(next.where((o) => o.gained).length, 3);
      expect(next.where((o) => o.sulked).length, 1);
      expect(growth().affinity, 12 + 3 - 1);
    });

    test('なかよし度 0 のときは下がらない（最低値 0）', () async {
      await patN(3, p: Personality.wary, gap: PatRules.calmAfter);
      await store().debugSetAffinity(0);
      final out = await patN(10, p: Personality.wary);
      expect(out.any((o) => o.reaction == PatReaction.angry), isTrue);
      expect(out.any((o) => o.sulked), isFalse);
      expect(growth().affinity, 0);
    });

    test('時間をあけると機嫌がなおる（続けた回数は保存され、再起動しても続く）', () async {
      await patN(5, p: Personality.wary);
      expect(growth().patStreak, 5);
      await launch();
      expect(growth().patStreak, 5, reason: '再起動しても機嫌は残る');
      final again = await store().pat(null, personality: Personality.wary);
      expect(again!.reaction, PatReaction.angry, reason: 'すぐなら続きとして数える');
      clock.advance(PatRules.calmAfter);
      final calm = await store().pat(null, personality: Personality.wary);
      expect(calm!.streak, 1);
      expect(calm.reaction.negative, isFalse);
      expect(calm.recovered, isTrue);
    });

    test('ホームと島で、加算の回数を共有する（別々に 3 回ずつにならない）', () async {
      final id = growth().id;
      await store().touchPet();
      await store().touchPet();
      expect(await store().touchResident(id), isTrue);
      expect(await store().touchResident(id), isFalse);
      expect(await store().touchPet(), isFalse);
      expect(pet(id).affinity, 3);
    });

    test('開発用：機嫌をもどす', () async {
      await patN(6, p: Personality.wary);
      await store().debugCalmPet(null);
      expect(growth().patStreak, 0);
      final o = await store().pat(null, personality: Personality.wary);
      expect(o!.streak, 1);
    });
  });
}
