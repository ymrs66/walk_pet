// Phase 6-7 段階1：表情・動作・セリフを 1 つの演出（シーン）にまとめる。報告書125・126。
//
// **論理の矛盾**（あってはいけない）と、**絵が足りないための見た目の課題**（数えるだけ）を分けて確かめる。
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/presentation/screens/game/home_tab.dart'
    show FoodChoice;
import 'package:walk_pet/data/db/dev_sandbox.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/home_life.dart';
import 'package:walk_pet/domain/pets/idle_talk.dart';
import 'package:walk_pet/domain/pets/mood.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/domain/pets/pet_lines.dart';
import 'package:walk_pet/domain/pets/scene.dart';
import 'package:walk_pet/domain/pets/sleep.dart';
import 'package:walk_pet/presentation/providers/ad_providers.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/screens/game/idle_behavior.dart';
import 'package:walk_pet/presentation/screens/game/scene_director.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_stage.dart';
import 'package:walk_pet/presentation/widgets/pet2/pet_sprite.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import '../phase4/audio_service_test.dart' show FakeAudioBackend;

/// 目を閉じている絵・まばたき・歩きの絵
const _closed = {
  PetExpression.sleep,
  PetExpression.blink,
  PetExpression.sitblink,
  PetExpression.walkblink,
  PetExpression.walk2blink,
  PetExpression.troubledblink,
  PetExpression.sittroubledblink,
  PetExpression.sulkyblink,
  PetExpression.sitsulkyblink,
};
const _walks = {
  PetExpression.walk,
  PetExpression.walk2,
  PetExpression.walkhappy,
  PetExpression.walk2happy,
  PetExpression.walkblink,
  PetExpression.walk2blink,
  PetExpression.walksleepy,
  PetExpression.walk2sleepy,
  PetExpression.walktroubled,
  PetExpression.walk2troubled,
  PetExpression.walksmile,
  PetExpression.walk2smile,
  PetExpression.walksulky,
  PetExpression.walk2sulky,
  PetExpression.walkangry,
  PetExpression.walk2angry,
};

/// 届いた顔と、それを歩き・座りに合わせた絵（段階3）
const _faces3 = {
  PetExpression.sleepy,
  PetExpression.troubled,
  PetExpression.sitsleepy,
  PetExpression.sittroubled,
  PetExpression.troubledblink,
  PetExpression.sittroubledblink,
};

/// 笑顔・不満・怒りの絵（報告書130）
const _faces4 = {
  PetExpression.smile,
  PetExpression.delighted,
  PetExpression.sulky,
  PetExpression.angry,
  PetExpression.sitsmile,
  PetExpression.sitdelighted,
  PetExpression.sitsulky,
  PetExpression.sulkyblink,
  PetExpression.sitsulkyblink,
  PetExpression.sitangry,
};

/// 不満・怒り（機嫌のよいときは出さない）
bool _cross(PetExpression x) =>
    x.name.contains('sulky') || x.name.contains('angry');

/// 口が笑った、ふつうの顔（元気のない状態では出さない）
const _plain = {
  PetExpression.normal,
  PetExpression.walk,
  PetExpression.walk2,
  PetExpression.sit,
  PetExpression.blink,
  PetExpression.walkblink,
  PetExpression.walk2blink,
};
const _smiles = {
  PetExpression.happy,
  PetExpression.walkhappy,
  PetExpression.walk2happy,
  PetExpression.sithappy,
  PetExpression.smile,
  PetExpression.walksmile,
  PetExpression.walk2smile,
  PetExpression.sitsmile,
  PetExpression.delighted,
  PetExpression.sitdelighted,
};

/// 元気のない状態の、ふだんの顔（怒り顔は、ときどきだけ）
const _faceOf = {
  PetMood.hungry: PetExpression.troubled,
  PetMood.grumpy: PetExpression.sulky,
  PetMood.crabby: PetExpression.sulky,
  PetMood.sulking: PetExpression.sulky,
  PetMood.sleepy: PetExpression.sleepy,
  PetMood.waking: PetExpression.sleepy,
};

final _moods = PetMood.values.where((m) => m != PetMood.egg).toList();

IdleContext _ctx(PetMood m, Personality p, Closeness c, {String? species}) =>
    IdleContext(
      personality: p,
      closeness: c,
      speciesId: species,
      time: IdleTime.evening,
      mood: m,
      sleeping: m == PetMood.asleep,
      hungry: m == PetMood.hungry,
      drowsy: m == PetMood.sleepy,
      favoriteFood: 'きのみ',
      residents: const [IdleResident(name: 'あし')],
      finds: const [
        IdleFind(materialName: 'たね', areaName: '草原', finderName: 'あし'),
      ],
      hasUnexplored: true,
      nearArea: true,
      nearGrowth: true,
      snack: 'いちご',
      bestPartner: c == Closeness.bestFriend,
    );

void main() {
  group('決まり', () {
    test('セリフは 3〜6 秒。読み上げを使っているときは 2 倍。無言なら 0', () {
      expect(SceneRules.talkFor(''), Duration.zero);
      expect(SceneRules.talkFor('ん'), SceneRules.talkMin);
      expect(SceneRules.talkFor('あ' * 80), SceneRules.talkMax);
      expect(SceneRules.talkFor('ん', slow: true), SceneRules.talkMin * 2);
    });

    test('優先順位：弱い演出は、強い演出に割り込めない。食べている最中は、何も割り込めない', () {
      for (final now in SceneRank.values) {
        for (final next in SceneRank.values) {
          expect(
            SceneRules.canReplace(now, next),
            now != SceneRank.eating && next.index <= now.index,
            reason: '$now → $next',
          );
        }
        expect(SceneRules.canReplace(null, now), isTrue);
      }
    });

    test('全部の機嫌 × 性格 × なかよし度 × 種族で、言えるセリフに論理の矛盾がない', () {
      final bad = <String>{};
      for (final m in _moods) {
        for (final p in Personality.values) {
          for (final c in Closeness.values) {
            for (final s in [null, ...IdleLines.bySpecies.keys]) {
              final x = _ctx(m, p, c, species: s);
              for (final t in IdleTalk.topics(x)) {
                final motion = MoodManner.of(m).motion(IdleTalk.motionOf(t));
                final closed =
                    m == PetMood.asleep ||
                    motion == IdleMotion.nap ||
                    motion == IdleMotion.yawn;
                for (final l in IdleTalk.lines(x, t)) {
                  final why = SceneCheck.conflict(
                    mood: m,
                    line: l,
                    eyesClosed: closed,
                    moving: false,
                  );
                  if (why != null) bad.add('$why：${m.name}・${t.name}「$l」');
                }
              }
            }
          }
        }
        for (final l in PetLines.forMood(m) ?? const <String>[]) {
          final why = SceneCheck.conflict(
            mood: m,
            line: l,
            eyesClosed: m == PetMood.asleep,
            moving: false,
          );
          if (why != null) bad.add('$why：状態のことば「$l」');
        }
      }
      expect(bad, isEmpty);
    });

    test('単調にならない：どの機嫌・性格でも、行動・しぐさ・話題が数種類ずつ残る。寝ているとき以外は歩く', () {
      final r = Random(7);
      for (final m in _moods.where((m) => m != PetMood.asleep)) {
        for (final p in Personality.values) {
          for (final c in Closeness.values) {
            final moves = <HomeMove>{}, gestures = <PetGesture>{};
            final topics = <IdleTopic>{};
            for (var i = 0; i < 300; i++) {
              moves.add(HomeLife.move(r, p, c, mood: m, canSit: true));
              gestures.add(HomeLife.gesture(r, p, c, mood: m));
              topics.add(IdleTalk.pick(_ctx(m, p, c), r).topic);
            }
            final why = '${m.name}・${p.name}・${c.name}';
            expect(moves.length, greaterThanOrEqualTo(3), reason: why);
            expect(gestures.length, greaterThanOrEqualTo(3), reason: why);
            expect(topics.length, greaterThanOrEqualTo(2), reason: why);
            expect(
              moves.intersection({
                HomeMove.stroll,
                HomeMove.wanderOff,
                HomeMove.pace,
              }),
              isNotEmpty,
              reason: '$why も歩く',
            );
            if (!MoodManner.of(m).playful) {
              expect(moves, isNot(contains(HomeMove.dash)), reason: why);
              expect(gestures, isNot(contains(PetGesture.hop)), reason: why);
            }
          }
        }
      }
    });

    test('機嫌で出やすさが変わる：満腹は座る・空腹は食べ物の話・すねると離れる', () {
      int moves(PetMood m, HomeMove x) {
        final r = Random(5);
        return [
          for (var i = 0; i < 2000; i++)
            HomeLife.move(
              r,
              Personality.friendly,
              Closeness.friend,
              mood: m,
              canSit: true,
            ),
        ].where((v) => v == x).length;
      }

      int food(PetMood m) {
        final r = Random(5);
        final x = _ctx(m, Personality.friendly, Closeness.friend);
        return [
          for (var i = 0; i < 2000; i++) IdleTalk.pick(x, r).topic,
        ].where((t) => t == IdleTopic.food).length;
      }

      const n = PetMood.normal;
      expect(
        moves(PetMood.stuffed, HomeMove.sit),
        greaterThan(moves(n, HomeMove.sit)),
      );
      expect(food(PetMood.hungry), greaterThan(food(n)));
      expect(food(PetMood.stuffed), 0);
      expect(
        moves(PetMood.sulking, HomeMove.wanderOff),
        greaterThan(moves(n, HomeMove.wanderOff)),
      );
      expect(moves(PetMood.sulking, HomeMove.comeClose), 0);
      expect(
        moves(PetMood.great, HomeMove.dash),
        greaterThan(moves(n, HomeMove.dash) ~/ 2),
      );
    });

    test('すねた顔・不機嫌な顔は「不満」。怒り顔を出しつづけない', () {
      for (final m in [PetMood.sulking, PetMood.crabby, PetMood.grumpy]) {
        expect(m.expression, PetExpression.sulky);
      }
      for (final m in _moods) {
        expect(m.expression, isNot(PetExpression.angry), reason: m.name);
        expect(SceneCheck.faceConflict(m, m.expression), isNull);
      }
      expect(
        SceneCheck.faceConflict(PetMood.good, PetExpression.angry),
        isNotNull,
      );
      expect(
        SceneCheck.faceConflict(PetMood.hungry, PetExpression.smile),
        isNotNull,
      );
    });

    test('仲間の訪問：はしゃげない機嫌では、はねない・追いかけない。すねていれば何も言わない', () {
      final r = Random(3);
      for (final m in _moods.where((m) => m != PetMood.asleep)) {
        final plays = <VisitPlay>{};
        for (final h in Personality.values) {
          for (final compat in [null, IslandCompat.nakayoshi]) {
            for (var i = 0; i < 60; i++) {
              final play = VisitRules.play(
                r,
                host: h,
                guest: Personality.friendly,
                compat: compat,
                mood: m,
              );
              plays.add(play);
              final plan = VisitRules.plan(
                r,
                play: play,
                host: h,
                guestName: 'あし',
                mood: m,
              );
              expect(
                SceneCheck.conflict(
                  mood: m,
                  line: plan.hostLine,
                  eyesClosed: false,
                  moving: false,
                ),
                isNull,
                reason: '${m.name}「${plan.hostLine}」',
              );
              // 来た子は、起きているあいだに言う
              expect(
                SceneCheck.sense(plan.guestLine),
                isNot(LineSense.sleeping),
              );
              if (m == PetMood.sulking) expect(plan.hostLine, isEmpty);
            }
          }
        }
        if (!MoodManner.of(m).playful) {
          expect(
            plays.intersection({VisitPlay.jumpTogether, VisitPlay.tag}),
            isEmpty,
            reason: m.name,
          );
        }
      }
    });

    test('呼べば、どの機嫌でも来る。走るのは、はしゃげるときだけ', () {
      for (final m in _moods) {
        final c = HomeLife.call(
          Personality.friendly,
          Closeness.bestFriend,
          mood: m,
        );
        if (!MoodManner.of(m).playful) expect(c, isNot(CallResponse.run));
      }
    });
  });

  group('演出の係', () {
    late SceneDirector d;
    late int cleared, ended;
    setUp(() {
      cleared = ended = 0;
      d = SceneDirector(onClear: () => cleared++, onEnd: () => ended++);
    });

    testWidgets('終わると、セリフも消える。替わると、前のつづきは呼ばない', (t) async {
      var next = 0;
      expect(d.play(const PetScene(SceneRank.idle, line: 'ねえ')), isTrue);
      expect(d.line, 'ねえ');
      expect(
        d.play(const PetScene(SceneRank.user, line: 'えへへ'), next: () => next++),
        isTrue,
      );
      expect(d.line, 'えへへ');
      expect(d.play(const PetScene(SceneRank.idle, line: 'だめ')), isFalse);
      expect(d.line, 'えへへ');
      await t.pump(SceneRules.talkMax);
      expect((d.line, d.now, next, ended), ('', null, 1, 0));
      d.play(const PetScene(SceneRank.user, line: 'あ'), next: () => next++);
      d.play(const PetScene(SceneRank.user, line: 'い'));
      await t.pump(SceneRules.talkMax);
      expect((d.line, next, ended), ('', 1, 1));
      expect(cleared, greaterThan(0));
      d.dispose();
    });

    testWidgets('止める・弱い演出だけ止める。タイマーは残らない', (t) async {
      d.play(const PetScene(SceneRank.user, line: 'あ'));
      d.dropFrom(SceneRank.visit);
      expect(d.line, 'あ');
      d.stop();
      expect(d.line, '');
      d.play(const PetScene(SceneRank.idle, line: 'い'));
      d.dropFrom(SceneRank.visit);
      expect(d.line, '');
      d.dispose();
    });
  });

  group('ホーム', () {
    late ProviderContainer c;
    late FakeClock clock;
    final day = DateTime(2026, 12, 12, 11);
    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;

    Future<void> settle(WidgetTester t, [int n = 8]) async {
      for (var i = 0; i < n; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 12)),
        );
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    /// 正式素材がない環境でも同じ結果になるように、わかどりの絵の一覧を作る
    final catalog = PetAssetCatalog([
      for (final x in {
        PetExpression.normal,
        PetExpression.happy,
        PetExpression.eat,
        PetExpression.sleep,
        PetExpression.blink,
        PetExpression.walk,
        PetExpression.walk2,
        PetExpression.sit,
        PetExpression.yawn,
        ..._walks,
        PetExpression.sithappy,
        PetExpression.sitblink,
        PetExpression.sityawn,
        ..._faces3,
        ..._faces4,
      })
        PetAssetEntry(
          file: 'x/${x.name}.webp',
          expression: x.name,
          status: 'final',
          species: 'sanpodori',
          stage: 'child',
          branch: 'base',
        ),
    ]);

    Future<void> open(
      WidgetTester t, {
      DayPhase? phase = DayPhase.day,
      bool sandbox = true,
    }) async {
      mockAdsPlatformChannel();
      clock = FakeClock(day)..install();
      addTearDown(clock.uninstall);
      await t.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => t.binding.setSurfaceSize(null));
      DevSandbox.active.value = sandbox;
      addTearDown(() => DevSandbox.active.value = false);
      await t.runAsync(() async {
        c = await createDbContainer(
          prefs: await preparePrefs({
            'onboarding_completed': true,
            'intro_shown': true,
            // 2 匹目の説明（Ver.2.1 Step 3）は見たことにする（このテストでは見ない）
            'hints_seen': ['partner'],
          }),
          health: FakeHealthRepository(steps: 0),
          locations: await tempLocations(),
          overrides: [
            audioBackendProvider.overrideWithValue(FakeAudioBackend()),
            petAssetCatalogProvider.overrideWith((ref) => catalog),
            petsProvider.overrideWith(
              (ref) => [
                ref.watch(growthProvider),
                const PetGrowth(
                  id: 'zz2',
                  speciesId: 'ashipo',
                  name: 'あし',
                  stage: GrowthStage.child,
                  branch: null,
                  energy: 10000,
                  affinity: 40,
                  stageSeen: GrowthStage.child,
                  isPartner: false,
                  form: 'normal',
                  createdAt: '2026-12-01',
                ),
              ],
            ),
          ],
        );
        await store().debugSetGrowth(GrowthStage.child, null);
        await store().markEvolutionSeen(store().snapshot.growth.id);
        for (var i = 0; i < 5; i++) {
          await store().debugAddFood('kinomi');
        }
        await store().debugSetSatiety(60);
        await store().debugRest();
      });
      c.read(dayPhaseOverrideProvider.notifier).state = phase;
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

    Future<void> run(WidgetTester t, double seconds) async {
      for (var i = 0; i < seconds * 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 6));
    }

    HomeStage stage(WidgetTester t) =>
        t.widget<HomeStage>(find.byType(HomeStage));
    PetExpression face(WidgetTester t) => t
        .widget<PetSprite>(
          // 舞台の子（Ver.2.1：上のミニアイコンにも同じ子の絵がある）
          find
              .descendant(
                of: find.byType(HomeStage),
                matching: find.byWidgetPredicate(
                  (w) => w is PetSprite && w.speciesId == 'sanpodori',
                ),
              )
              .first,
        )
        .expression;

    /// パートナーの吹き出し
    String line(WidgetTester t) {
      final b = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_SpeechBubble',
      );
      return b.evaluate().isEmpty
          ? ''
          : (t.widget(b.first) as dynamic).text as String;
    }

    for (final m in _moods) {
      testWidgets('眺めつづけても、論理の矛盾がない：${m.label}', (t) async {
        await open(t, phase: m == PetMood.asleep ? DayPhase.night : null);
        c.read(moodOverrideProvider.notifier).state = m;
        c.read(idleFastProvider.notifier).state = true;
        await run(t, 7); // 前の状態の反応が終わる
        final bad = <String>{};
        final got = <PetExpression>{};
        var talk = 0.0, longest = 0.0, shortage = 0, steps = 0;
        var last = stage(t).controller.actor.u, before = line(t);
        // 150 秒。めったに歩かない状態（満腹・ねおき）は、歩くところを見るまで（長くて 10 分）
        for (
          var i = 0;
          i < 1500 || m != PetMood.asleep && steps <= 20 && i < 6000;
          i++
        ) {
          await t.pump(const Duration(milliseconds: 100));
          final a = stage(t).controller.actor;
          final x = face(t);
          final l = line(t);
          final moving = (a.u - last).abs() > 1e-4;
          last = a.u;
          if (moving) steps++;
          final why = SceneCheck.conflict(
            mood: m,
            line: l,
            eyesClosed: _closed.contains(x),
            // まばたきの一瞬は、目を閉じたうちに入れない
            moving:
                moving &&
                (x == PetExpression.sleep || x == PetExpression.sitblink),
            running: a.running,
            eating: x == PetExpression.eat,
          );
          if (why != null) bad.add('$why「$l」${x.name}');
          // 絵がある子は、進んでいる間は必ず歩きの絵（一瞬のまばたきも入らない）
          if (a.stepping && !_walks.contains(x)) {
            bad.add('歩きの絵でないのに、すべっている：${x.name}');
          }
          // 笑った顔は、うれしくしてよい状態だけ。すねて・おなかがすいて笑わない
          if (_smiles.contains(x) && !MoodManner.of(m).warm) {
            bad.add('${m.name}なのに笑っている：${x.name}');
          }
          if (_smiles.contains(x) && SceneCheck.sense(l) == LineSense.cross) {
            bad.add('笑って「$l」');
          }
          if (_cross(x) && MoodManner.of(m).warm) {
            bad.add('${m.name}なのに怒っている：${x.name}');
          }
          // 空腹・不機嫌・眠い・すねている：いつもの顔にもどらない
          if (_faceOf[m] != null && _plain.contains(x)) {
            bad.add('${m.name}なのに ふつうの顔：${x.name}');
          }
          got.add(x);
          talk = l.isNotEmpty && l == before ? talk + 0.1 : 0;
          before = l;
          longest = max(longest, talk);
          final want = m.expression;
          final shown = catalog
              .resolve('sanpodori', GrowthStage.child, null, want)
              .path!;
          if (SceneCheck.missingArt(
            want,
            shown.contains('normal')
                ? PetExpression.normal
                : PetExpression.happy,
          )) {
            shortage++;
          }
        }
        expect(bad, isEmpty, reason: m.name);
        if (_faceOf[m] case final f?) {
          expect(
            got,
            contains(m == PetMood.hungry ? PetExpression.hungry : f),
            reason: m.name,
          );
          expect(
            got.any((x) => _walks.contains(x) && x.name.endsWith(f.name)),
            isTrue,
            reason: '${m.name}：歩いている間も、その顔 $got',
          );
        }
        expect(longest, lessThanOrEqualTo(6.2), reason: '古いセリフが残らない');
        m == PetMood.asleep
            ? expect(steps, 0)
            : expect(steps, greaterThan(20), reason: '単調にならない（歩く）');
        expect(shortage, 0, reason: '絵がそろったので、代わりの顔は出ない（段階3）');
        await close(t);
      });
    }

    testWidgets('食べている最中：だまって・動かない。なでた分は数えて、反応は感想のあと', (t) async {
      await open(t);
      await run(t, 7);
      final before = store().snapshot.growth;
      await t.tap(find.text('ごはん').first);
      await settle(t);
      await run(t, 8); // ゆっくり選ぶ
      await t.tap(find.byType(FoodChoice).first);
      for (var i = 0; i < 40 && face(t) != PetExpression.eat; i++) {
        await settle(t, 1);
      }
      expect(face(t), PetExpression.eat);
      expect(line(t), '', reason: '食べおわる前に、感想を言わない');
      // 食べている間に：なでる・地面を呼ぶ・開発メニューから走らせる
      final u = stage(t).controller.actor.u;
      await t.tap(find.byKey(const Key('pet-body')));
      await t.tapAt(
        t.getRect(find.byKey(const Key('home-ground'))).bottomLeft +
            const Offset(12, -12),
      );
      c.read(homeLifeDevProvider.notifier).state = const HomeLifeDevRequest(
        1,
        HomeMove.dash,
      );
      await settle(t, 4);
      expect((face(t), line(t)), (PetExpression.eat, ''));
      expect(stage(t).controller.actor.u, u);
      var first = '';
      for (var i = 0; i < 40 && first.isEmpty; i++) {
        await settle(t, 1);
        first = line(t);
      }
      expect(first, contains('きのみ'), reason: '先に、ごはんの感想');
      await run(t, 6.2);
      final after = store().snapshot.growth;
      expect(after.touchesToday, before.touchesToday + 1, reason: 'なでた分は数える');
      expect(line(t), isNotEmpty, reason: 'そのあと、なでた反応');
      expect(line(t), isNot(first));
      await run(t, 7);
      expect(line(t), isNot(first));
      await close(t);
    });

    testWidgets('なでている間は、自発の動き・ひとことが割り込まない。終わったら今の状態の顔', (t) async {
      await open(t);
      await run(t, 7);
      c.read(idleFastProvider.notifier).state = true;
      for (var i = 0; i < 6; i++) {
        await t.tap(find.byKey(const Key('pet-body')));
        await settle(t, 3);
        final said = line(t);
        expect(said, isNotEmpty);
        final u = stage(t).controller.actor.u;
        c.read(idleDevRequestProvider.notifier).state = IdleDevRequest(
          i + 1,
          IdleTopic.hop,
        );
        await run(t, 1.5);
        expect(line(t), said);
        expect(stage(t).controller.actor.u, u);
      }
      c.read(moodOverrideProvider.notifier).state = PetMood.stuffed;
      await run(t, 14);
      expect(stage(t).expression, PetExpression.smile);
      await close(t);
    });

    testWidgets('眠る時間になったら、見ている間に眠る。前のセリフ・歩きは残らない', (t) async {
      await open(t, phase: null, sandbox: false);
      final g = store().snapshot.growth;
      DateTime? night;
      for (var d = 0; d < 8 && night == null; d++) {
        for (var m = 0; m < 300 && night == null; m++) {
          final at = DateTime(2026, 12, 13 + d, 21).add(Duration(minutes: m));
          if (SleepRules.of(g, at) == PetRest.sleeping &&
              SleepRules.of(g, at.subtract(const Duration(minutes: 1))) !=
                  PetRest.sleeping) {
            night = at;
          }
        }
      }
      clock.setTo(night!.subtract(const Duration(minutes: 1)));
      await run(t, 12);
      expect(stage(t).sleeping, isFalse);
      c.read(homeLifeDevProvider.notifier).state = const HomeLifeDevRequest(
        1,
        HomeMove.stroll,
      );
      clock.setTo(night);
      await run(t, SceneRules.checkEvery.inSeconds + 1);
      expect(stage(t).sleeping, isTrue, reason: '10 秒ほどで気づく');
      expect(face(t), PetExpression.sleep);
      final u = stage(t).controller.actor.u;
      for (var i = 0; i < 200; i++) {
        await t.pump(const Duration(milliseconds: 100));
        expect(
          {
                LineSense.sleeping,
                LineSense.drowsy,
              }.contains(SceneCheck.sense(line(t))) ||
              line(t).isEmpty,
          isTrue,
          reason: line(t),
        );
      }
      expect(stage(t).controller.actor.u, u);
      await close(t);
    });

    testWidgets('裏に回るとセリフを消し、もどったら今の状態から始める（古い状態を見せない）', (t) async {
      await open(t);
      await run(t, 7);
      c.read(idleDevRequestProvider.notifier).state = const IdleDevRequest(
        1,
        IdleTopic.musing,
      );
      await run(t, 1.5);
      expect(line(t), isNotEmpty);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        t.binding.handleAppLifecycleStateChanged(s);
      }
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      c.read(moodOverrideProvider.notifier).state = PetMood.hungry;
      await t.pump(const Duration(minutes: 5));
      for (final s in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        t.binding.handleAppLifecycleStateChanged(s);
      }
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(stage(t).mood, PetMood.hungry);
      expect(SceneCheck.sense(line(t)), LineSense.hungry);
      await run(t, 6.5);
      expect(SceneCheck.sense(line(t)), isNot(LineSense.merry));
      await close(t);
    });

    testWidgets('ごほうびの喜び：広告・ダイアログの間は待ち、終わってから 1 回だけ', (t) async {
      await open(t);
      await run(t, 7);
      final gate = c.read(fullScreenAdGateProvider);
      expect(gate.tryAcquire(), isTrue);
      await t.pump();
      cheerPet(c.read(petJoyProvider.notifier), 'もらった！');
      await run(t, 10);
      expect(line(t), '', reason: '広告の裏で終わらせない');
      gate.release();
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(line(t), 'もらった！');
      await run(t, 7);
      var again = 0;
      for (var i = 0; i < 100; i++) {
        await t.pump(const Duration(milliseconds: 100));
        if (line(t) == 'もらった！') again++;
      }
      expect(again, 0, reason: '2 回出さない');

      // ダイアログの間
      final ctx = t.element(find.byType(HomeStage));
      showDialog<void>(
        context: ctx,
        builder: (_) => const AlertDialog(content: Text('かくれている')),
      );
      await run(t, 0.5);
      cheerPet(c.read(petJoyProvider.notifier), 'ふたつめ！');
      await run(t, 8);
      expect(line(t), '');
      Navigator.of(ctx).pop();
      await run(t, 0.6);
      expect(line(t), 'ふたつめ！');
      await close(t);
    });

    testWidgets('大事なお知らせ：広告の間は出さず・記録もしない。ふつうの表示に消されない', (t) async {
      await open(t);
      final gate = c.read(fullScreenAdGateProvider)..tryAcquire();
      await t.pump();
      // 目標（なかよし度 30）を達成する
      await t.runAsync(() => store().debugSetAffinity(40));
      await settle(t);
      final fresh = c.read(achievementsProvider).where((r) => !r.seen);
      expect(fresh, isNotEmpty);
      await run(t, 8);
      final notice = find.byKey(const Key('achievement-done'));
      expect(notice, findsNothing);
      expect(c.read(achievementsProvider).any((r) => !r.seen), isTrue);
      gate.release();
      await run(t, 1);
      // 成長の演出などがあれば、閉じる
      for (var i = 0; i < 80 && notice.evaluate().isEmpty; i++) {
        for (final label in ['やったー！', 'とじる', 'つづける']) {
          if (find.text(label).evaluate().isNotEmpty) {
            await t.tap(find.text(label).first, warnIfMissed: false);
          }
        }
        await settle(t, 2);
      }
      expect(notice, findsOneWidget);
      // 出ている間に、ごはん（ふつうの表示）をしても、先に消えない
      await t.tap(find.text('ごはん').first, warnIfMissed: false);
      await settle(t);
      if (find.byType(FoodChoice).evaluate().isNotEmpty) {
        await t.tap(find.byType(FoodChoice).first);
        await settle(t, 4);
      }
      expect(notice, findsOneWidget);
      await run(t, 12);
      expect(notice, findsNothing);
      expect(c.read(achievementsProvider).any((r) => !r.seen), isFalse);
      await close(t);
    });

    testWidgets('大事なお知らせ：出ている間にほかの画面で隠れたら、もどったときにもう一度', (t) async {
      await open(t);
      await run(t, 1);
      await t.runAsync(() => store().debugSetAffinity(40));
      final notice = find.byKey(const Key('achievement-done'));
      for (var i = 0; i < 40 && notice.evaluate().isEmpty; i++) {
        await settle(t, 1);
      }
      expect(notice, findsOneWidget);
      await run(t, 0.5);
      final ctx = t.element(find.byType(HomeStage));
      showDialog<void>(
        context: ctx,
        builder: (_) => const AlertDialog(content: Text('かくれている')),
      );
      await run(t, 12);
      Navigator.of(ctx).pop();
      await run(t, 1);
      expect(notice, findsOneWidget, reason: '見えていなかった分を、出しなおす');
      await run(t, 15);
      expect(notice, findsNothing, reason: '見えたら、もう出さない');
      await close(t);
    });

    testWidgets('どうぐの効果の終わりと、目標の達成が同時：1 つずつ、両方見える', (t) async {
      await open(t);
      await run(t, 7);
      final gate = c.read(fullScreenAdGateProvider)..tryAcquire();
      await t.pump();
      await t.runAsync(() async {
        await store().debugAddSpecialItem('magic_compass', 1);
        await store().useSpecialItem('magic_compass', stepsConfirmed: true);
        await store().debugEndBoosts();
        await store().debugSetAffinity(40);
      });
      await settle(t);
      gate.release();
      await t.pump();
      final keys = ['boost-ended', 'achievement-done'];
      final seen = <String, int>{for (final k in keys) k: 0};
      for (var i = 0; i < 200; i++) {
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pump(const Duration(milliseconds: 100));
        final now = keys.where((k) => find.byKey(Key(k)).evaluate().isNotEmpty);
        for (final k in now) {
          seen[k] = seen[k]! + 1;
        }
      }
      for (final k in keys) {
        expect(seen[k], greaterThan(30), reason: '$k を 3 秒以上出す');
      }
      await close(t);
    });

    testWidgets('パートナーを替えたら、前の子のセリフ・食後の反応は出ない', (t) async {
      await open(t);
      await run(t, 7);
      await t.runAsync(() async {
        await store().debugSetGrowth(GrowthStage.adult, 'genki');
        await store().markEvolutionSeen(store().snapshot.growth.id);
      });
      await settle(t);
      await run(t, 7);
      await t.tap(find.byKey(const Key('pet-body')));
      await settle(t, 3);
      final said = line(t);
      expect(said, isNotEmpty);
      await t.runAsync(() => store().adoptEgg('ashipo', 'てくた'));
      expect(store().snapshot.growth.speciesId, 'ashipo');
      await settle(t, 3);
      for (var i = 0; i < 80; i++) {
        expect(line(t), isNot(said));
        await t.pump(const Duration(milliseconds: 100));
      }
      await close(t);
    });

    testWidgets('吹き出しが出る・消えるで、ペットの大きさや場所が変わらない', (t) async {
      await open(t);
      await run(t, 7);
      Rect pet() => t.getRect(find.byKey(const Key('home-ground')));
      expect(line(t), '');
      final empty = pet();
      c.read(idleDevRequestProvider.notifier).state = const IdleDevRequest(
        1,
        IdleTopic.musing,
      );
      await run(t, 1.5);
      expect(line(t), isNotEmpty);
      expect(pet(), empty);
      await close(t);
    });
  });
}
