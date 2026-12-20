// Phase 6-6d：動きの絵（まばたき・歩き・座り）。報告書124。
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/home_life.dart';
import 'package:walk_pet/domain/pets/idle_talk.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_actor.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_sky.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_stage.dart';
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';
import 'package:walk_pet/presentation/widgets/pet2/pet_sprite.dart';

PetGrowth _pet(String id, String species, {bool partner = false}) => PetGrowth(
  id: id,
  speciesId: species,
  name: 'なまえ$id',
  stage: GrowthStage.child,
  branch: null,
  energy: 10000,
  affinity: 40,
  stageSeen: GrowthStage.child,
  isPartner: partner,
  form: 'normal',
  createdAt: '2026-12-01',
);

const _basic = [
  PetExpression.normal,
  PetExpression.happy,
  PetExpression.eat,
  PetExpression.sleep,
];
const _motion = [
  PetExpression.blink,
  PetExpression.walk,
  PetExpression.walk2,
  PetExpression.sit,
];
const _made = [
  PetExpression.yawn,
  PetExpression.walkhappy,
  PetExpression.walk2happy,
  PetExpression.walkblink,
  PetExpression.walk2blink,
  PetExpression.sithappy,
  PetExpression.sitblink,
  PetExpression.sityawn,
];

/// 眠い顔・困り顔と、歩き・座りに合わせた絵（段階3）
const _moody = [
  PetExpression.sleepy,
  PetExpression.troubled,
  PetExpression.walksleepy,
  PetExpression.walk2sleepy,
  PetExpression.sitsleepy,
  PetExpression.walktroubled,
  PetExpression.walk2troubled,
  PetExpression.sittroubled,
  PetExpression.troubledblink,
  PetExpression.sittroubledblink,
];

/// 笑顔・不満・怒りの歩き・座り（報告書130）
const _more = [
  PetExpression.walksmile,
  PetExpression.walk2smile,
  PetExpression.sitsmile,
  PetExpression.sitdelighted,
  PetExpression.walksulky,
  PetExpression.walk2sulky,
  PetExpression.sitsulky,
  PetExpression.walkangry,
  PetExpression.walk2angry,
  PetExpression.sitangry,
];
const _moving = {PetExpression.walk, PetExpression.walk2, PetExpression.sit};

void main() {
  group('決まり', () {
    test('座る：絵があるすがただけ。どの性格でも座る。眠そうなときは ふえる', () {
      for (final p in Personality.values) {
        int sits({required bool can, bool drowsy = false}) {
          final r = Random(3);
          return [
            for (var i = 0; i < 2000; i++)
              HomeLife.move(
                r,
                p,
                Closeness.friend,
                canSit: can,
                drowsy: drowsy,
              ),
          ].where((m) => m == HomeMove.sit).length;
        }

        expect(sits(can: false), 0);
        expect(sits(can: false, drowsy: true), 0);
        expect(sits(can: true), greaterThan(0));
        expect(
          sits(can: true, drowsy: true),
          greaterThan(sits(can: true)),
          reason: p.name,
        );
      }
    });

    test('歩き：足が交互に出る。体は浮かず、頭の揺れは大きさの 2% まで（止まる瞬間の沈みこみを除く）', () {
      final a = HomeActor()..setPace(0.3, 3.6);
      a.run(const [WalkTo(1)]);
      final feet = <bool>[];
      for (var i = 0; i < 600 && a.busy; i++) {
        a.tick(1 / 60);
        final p = a.pose(IdleStyle.hop, 200, drawn: true);
        expect(p.dy, 0);
        expect(p.rot.abs(), lessThan(0.02));
        if (a.stepping && a.settle == 0) {
          expect((p.sy - 1).abs(), lessThan(0.02));
        }
        if (a.stepping && (feet.isEmpty || feet.last != a.otherFoot)) {
          feet.add(a.otherFoot);
        }
      }
      expect(feet.length, greaterThanOrEqualTo(8));
      expect(a.busy, isFalse);
      expect(a.stepping, isFalse);
      final end = a.pose(IdleStyle.hop, 200, drawn: true);
      expect((end.dy, end.sx, end.sy), (0, 1, 1));
    });

    test('向きを変えている間は、横向きの絵を出さず、進まない', () {
      final a = HomeActor()..setPace(0.5, 3.6);
      a.run(const [WalkTo(-1)]);
      for (var i = 0; i < 8; i++) {
        a.tick(1 / 60);
        if (a.facing > -0.4) {
          expect(a.stepping, isFalse);
          expect(a.u, 0);
        }
      }
      while (a.facing > -0.4) {
        a.tick(1 / 60);
      }
      a.tick(1 / 60);
      expect(a.stepping, isTrue);
      expect(a.u, lessThan(0));
    });

    test('座る ↔ 立つ：絵が入れ替わる瞬間も、頭の高さが飛ばない。立ち上がってから歩く', () {
      final a = HomeActor()..setPace(0.5, 3.6);
      // 座った絵の高さ（立った絵を 1 として）
      double top() {
        final seated = a.sitting >= 0.5;
        return a.sitPose(seated: seated).sy * (seated ? 0.81 : 1);
      }

      a.run(const [Sit(2), WalkTo(1)]);
      var before = top(), stood = false;
      for (var i = 0; i < 600 && a.busy; i++) {
        a.tick(1 / 60);
        expect((top() - before).abs(), lessThan(0.03));
        before = top();
        if (a.u > 0) {
          expect(a.sitting, 0);
          stood = true;
        }
      }
      expect(stood, isTrue);
      expect(a.u, 1);
    });
  });

  group('形と顔から、絵を 1 枚に決める（段階2）', () {
    bool all(PetExpression _) => true;
    test('全部そろっているとき', () {
      const p = PetPose.values;
      expect(
        [for (final x in p) x.wearing(PetExpression.happy, all)],
        [
          PetExpression.walkhappy,
          PetExpression.walk2happy,
          PetExpression.sithappy,
        ],
      );
      // 満腹の顔は、近い気持ち（笑顔）で
      expect(
        PetPose.walk.wearing(PetExpression.satisfied, all),
        PetExpression.walkhappy,
      );
      expect(
        PetPose.sit.wearing(PetExpression.yawn, all),
        PetExpression.sityawn,
      );
      for (final x in p) {
        expect(x.wearing(PetExpression.normal, all), x.plain);
        // 空腹は、困り顔の絵で
        for (final f in [PetExpression.troubled, PetExpression.hungry]) {
          expect(x.wearing(f, all)!.name, '${x.name}troubled');
        }
        for (final f in [
          PetExpression.smile,
          PetExpression.sulky,
          PetExpression.angry,
        ]) {
          expect(x.wearing(f, all)!.name, '${x.name}${f.name}');
          // 合わせた絵がまだない子：笑顔は喜び、不満・怒りは困り顔で
          bool old(PetExpression f) => !_more.contains(f);
          expect(
            x.wearing(f, old)!.name,
            '${x.name}${f == PetExpression.smile ? 'happy' : 'troubled'}',
          );
        }
        expect(x.wearing(PetExpression.sleepy, all)!.name, '${x.name}sleepy');
        // 合う絵がない気持ちは、うその顔をせず「ない」と答える
        expect(x.wearing(PetExpression.eat, all), isNull, reason: '$x');
        bool before(PetExpression f) =>
            !_moody.contains(f) && !_more.contains(f);
        expect(x.wearing(PetExpression.sleepy, before), isNull);
        expect(x.wearing(PetExpression.hungry, before), isNull);
      }
    });
    test('合成した絵がない・体の形の絵がない', () {
      bool plain(PetExpression x) => _moving.contains(x);
      expect(PetPose.sit.wearing(PetExpression.happy, plain), isNull);
      expect(
        PetPose.sit.wearing(PetExpression.normal, plain),
        PetExpression.sit,
      );
      expect(PetPose.sit.wearing(PetExpression.happy, (_) => false), isNull);
    });
    test('絵の一覧にないときの代わりは、同じ体の形', () {
      for (final x in PetPose.values) {
        for (final f in [..._made, ..._moody, ..._more]) {
          if (!f.name.startsWith(x.name)) continue;
          if (x == PetPose.walk && f.name.startsWith('walk2')) continue;
          expect(f.fallbacks, [x.plain], reason: f.name);
        }
      }
      expect(PetExpression.yawn.fallbacks, [PetExpression.sleep]);
    });
  });

  group('画面', () {
    late HomeStageController stage;
    late LivelyPetController control;
    late SharedPreferences prefs;
    late ProviderContainer box;
    final petsP = StateProvider<List<PetGrowth>>((ref) => const []);

    setUp(() async {
      stage = HomeStageController();
      control = LivelyPetController();
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    Future<void> show(
      WidgetTester t, {
      String partner = 'sanpodori',
      PetExpression expression = PetExpression.normal,
      bool sleeping = false,
      bool active = true,
      bool reduced = false,
      bool motion = true,
      bool made = false,
      bool moody = false,
    }) async {
      PetAssetEntry e(String s, PetExpression x) => PetAssetEntry(
        file: 'x/${s}__child__base__${x.name}.webp',
        expression: x.name,
        status: 'final',
        species: s,
        stage: 'child',
        branch: 'base',
      );
      final catalog = PetAssetCatalog([
        for (final s in ['sanpodori', 'ashipo'])
          for (final x in _basic) e(s, x),
        if (motion)
          for (final x in _motion) e('sanpodori', x),
        if (made)
          for (final x in _made) e('sanpodori', x),
        if (moody) ...[
          for (final x in _moody) e('sanpodori', x),
          e('ashipo', PetExpression.sleepy),
          e('ashipo', PetExpression.troubled),
        ],
      ]);
      final other = partner == 'ashipo' ? 'sanpodori' : 'ashipo';
      final pets = [_pet('1', partner, partner: true), _pet('2', other)];
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            petAssetCatalogProvider.overrideWith((ref) => catalog),
            petsProvider.overrideWith((ref) => ref.watch(petsP)),
            petsP.overrideWith((ref) => pets),
          ],
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 360,
                    height: 250,
                    child: HomeStage(
                      controller: stage,
                      sky: HomeSkyController(),
                      petControl: control,
                      pet: pets.first,
                      expression: expression,
                      sleeping: sleeping,
                      drowsy: () => false,
                      size: 200,
                      phase: DayPhase.day,
                      active: active,
                      canAct: () => true,
                      // ふとした表情は face_whim_test.dart で確かめる
                      quiet: () => false,
                      onPat: () {},
                      onCall: () {},
                      onSay: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      box = ProviderScope.containerOf(t.element(find.byType(HomeStage)));
      await t.pump();
      await t.pump();
    }

    Finder of(String species) =>
        find.byWidgetPredicate((w) => w is PetSprite && w.speciesId == species);
    PetExpression face(WidgetTester t, [String s = 'sanpodori']) =>
        t.widget<PetSprite>(of(s)).expression;
    Future<void> dev(WidgetTester t, Object what) async {
      box
          .read(homeLifeDevProvider.notifier)
          .update((r) => HomeLifeDevRequest((r?.seq ?? 0) + 1, what));
      await t.pump();
    }

    /// [seconds] のあいだに出た絵
    Future<Set<PetExpression>> seen(
      WidgetTester t,
      double seconds, {
      String species = 'sanpodori',
    }) async {
      final out = <PetExpression>{};
      for (var i = 0; i < seconds * 25; i++) {
        await t.pump(const Duration(milliseconds: 40));
        if (of(species).evaluate().length == 1) out.add(face(t, species));
      }
      return out;
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 6));
    }

    testWidgets('歩く：2 枚が交互に出て、止まると正面の絵にもどる', (t) async {
      await show(t);
      await dev(t, HomeMove.stroll);
      expect(
        await seen(t, 1.2),
        containsAll([PetExpression.walk, PetExpression.walk2]),
      );
      stage.halt();
      await t.pump(const Duration(milliseconds: 40));
      await t.pump(const Duration(milliseconds: 40));
      expect(face(t), PetExpression.normal);
      await close(t);
    });

    testWidgets('座る → 立つ。座っている間はその場から動かない', (t) async {
      await show(t);
      await dev(t, HomeMove.sit);
      await seen(t, 1.5);
      expect(face(t), PetExpression.sit);
      final u = stage.actor.u;
      await seen(t, 5);
      expect(face(t), PetExpression.sit);
      expect(stage.actor.u, u);
      stage.halt();
      await seen(t, 0.6);
      expect(face(t), PetExpression.normal);
      await close(t);
    });

    testWidgets('なでる・ごはん・おひるねは、歩き・座りの絵より先。終わったら立っている', (t) async {
      for (final what in [HomeMove.stroll, HomeMove.sit]) {
        await show(t);
        await dev(t, what);
        // 近くまでの散歩はすぐ終わるので、その絵が出た瞬間を待つ
        for (var i = 0; i < 40 && !_moving.contains(face(t)); i++) {
          await t.pump(const Duration(milliseconds: 40));
        }
        expect(_moving, contains(face(t)), reason: '$what');
        stage.halt();
        control.react(PatReaction.happy);
        await t.pump();
        expect(face(t), PetExpression.happy, reason: '$what → なでる');
        expect(await seen(t, 2), isNot(contains(PetExpression.sit)));
        control.eat(control.celebrate);
        await t.pump();
        expect(face(t), PetExpression.eat);
        await seen(t, 4);
        control.nap(const Duration(seconds: 2));
        await t.pump();
        expect(face(t), PetExpression.sleep);
        await close(t);
      }
    });

    testWidgets('眠っている間・動きを減らす設定：歩き・座り・まばたきの絵を出さない', (t) async {
      for (final (sleeping, reduced) in [(true, false), (false, true)]) {
        await show(t, sleeping: sleeping, reduced: reduced);
        await dev(t, HomeMove.sit);
        await t.tapAt(const Offset(20, 230));
        final got = await seen(t, 20);
        expect(got.intersection({..._motion}), isEmpty);
        expect(stage.actor.sitting, 0, reason: '眠った絵をつぶさない');
        expect(stage.actor.u, 0);
        await close(t);
      }
    });

    testWidgets('ごきげん・満腹の笑顔のときも、歩き・座りの絵を使う。立ち絵をつぶしたままにしない', (t) async {
      for (final x in [PetExpression.smile, PetExpression.happy]) {
        await show(t, expression: x);
        await dev(t, HomeMove.stroll);
        expect(
          await seen(t, 1.2),
          containsAll([PetExpression.walk, PetExpression.walk2]),
        );
        stage.halt();
        await seen(t, 0.5);
        expect(face(t), x);
        await dev(t, HomeMove.sit);
        await seen(t, 1.5);
        expect(face(t), PetExpression.sit, reason: x.name);
        await close(t);
      }
    });

    testWidgets('ごきげん：笑って歩き、ときどき ふつうの顔・まばたき。顔は短い間に何度も変わらない', (t) async {
      await show(t, expression: PetExpression.happy, made: true);
      final count = <PetExpression, int>{};
      var changes = 0, steps = 0;
      bool? smiling;
      // まばたきは偶然なので、歩きながらのまばたきが出るまで（長くて 16 分相当）見る
      bool blinked() => count.keys.any((x) => x.name.endsWith('blink'));
      for (var i = 0; i < 4 * 60 * 25 || !blinked() && i < 16 * 60 * 25; i++) {
        if (i % 150 == 0) await dev(t, HomeMove.pace);
        await t.pump(const Duration(milliseconds: 40));
        // 止まった瞬間（仲間をつかまえた など）は、もう正面の絵で反応する
        if (!stage.actor.stepping || !stage.actor.walking) {
          smiling = null;
          continue;
        }
        steps++;
        final x = face(t);
        count[x] = (count[x] ?? 0) + 1;
        expect(x.name, startsWith('walk'), reason: '歩きの絵のまま、顔だけ変わる');
        if (x.name.endsWith('blink')) continue;
        final s = x.name.endsWith('happy');
        if (smiling != null && s != smiling) changes++;
        smiling = s;
      }
      int of(Iterable<PetExpression> xs) =>
          xs.fold(0, (a, x) => a + (count[x] ?? 0));
      final smile = of([PetExpression.walkhappy, PetExpression.walk2happy]);
      expect(smile / steps, inInclusiveRange(0.35, 0.85), reason: '$count');
      expect(
        of([PetExpression.walk, PetExpression.walk2]),
        greaterThan(0),
        reason: '固まった笑顔にしない',
      );
      expect(
        of([PetExpression.walkblink, PetExpression.walk2blink]),
        greaterThan(0),
      );
      // 2.8 秒に 1 回より多くは変わらない
      expect(changes, lessThanOrEqualTo(steps * 0.04 / 2.8 + 1));
      await close(t);
    });

    testWidgets('ふつうの機嫌：歩くときは ふつうの顔とまばたき。走っている間だけ笑う', (t) async {
      await show(t, made: true);
      for (final (move, smile) in [
        (HomeMove.stroll, false),
        (HomeMove.dash, true),
      ]) {
        final got = <PetExpression>{};
        await dev(t, move);
        for (var i = 0; i < 150; i++) {
          await t.pump(const Duration(milliseconds: 40));
          if (stage.actor.stepping && stage.actor.running == smile) {
            got.add(face(t));
          }
        }
        expect(
          got.any((x) => x.name.endsWith('happy')),
          smile,
          reason: '$move $got',
        );
      }
      await close(t);
    });

    testWidgets('おなかすいた・眠そう：歩いても座っても、笑わない', (t) async {
      for (final x in [PetExpression.hungry, PetExpression.sleepy]) {
        await show(t, expression: x, made: true);
        final got = <PetExpression>{};
        for (final m in [HomeMove.pace, HomeMove.sit, HomeMove.dash]) {
          await dev(t, m);
          got.addAll(await seen(t, 6));
        }
        expect(got.where((x) => x.name.contains('happy')), isEmpty);
        await close(t);
      }
    });

    testWidgets('空腹・不機嫌・眠い：立つ・歩く・座る・まばたきの、どれも同じ気持ちの顔', (t) async {
      for (final (x, set) in [
        (
          PetExpression.hungry,
          {
            PetExpression.hungry, // 絵の係が、困り顔で出す
            PetExpression.walktroubled,
            PetExpression.walk2troubled,
            PetExpression.sittroubled,
            PetExpression.troubledblink,
            PetExpression.sittroubledblink,
          },
        ),
        (
          PetExpression.sleepy,
          {
            PetExpression.sleepy,
            PetExpression.walksleepy,
            PetExpression.walk2sleepy,
            PetExpression.sitsleepy,
            PetExpression.sleep, // ゆっくり閉じる
            PetExpression.sitblink,
          },
        ),
      ]) {
        await show(t, expression: x, made: true, moody: true);
        final got = <PetExpression>{};
        for (var i = 0; i < 8; i++) {
          await dev(t, i.isEven ? HomeMove.pace : HomeMove.sit);
          for (var k = 0; k < 200; k++) {
            await t.pump(const Duration(milliseconds: 40));
            // 遊びに来た子と いっしょに喜ぶ間は、数えない
            if (stage.guestId != null) continue;
            final f = face(t);
            got.add(f);
            // 目を閉じたまま歩かない
            if (f == PetExpression.sleep || f == PetExpression.sitblink) {
              expect(stage.actor.stepping, isFalse);
            }
          }
          stage.halt();
          for (var k = 0; k < 225; k++) {
            await t.pump(const Duration(milliseconds: 40));
            if (stage.guestId == null) got.add(face(t));
          }
        }
        expect(got, set, reason: x.name);
        await close(t);
      }
    });

    testWidgets('眠い：ゆっくり目を閉じて、また眠い顔にもどる。すがたに歩きの絵がなくても同じ', (t) async {
      for (final s in ['sanpodori', 'ashipo']) {
        await show(
          t,
          partner: s,
          expression: PetExpression.sleepy,
          moody: true,
        );
        stage.halt();
        var closed = 0, longest = 0;
        final got = <PetExpression>{};
        for (var i = 0; i < 60 * 25; i++) {
          await t.pump(const Duration(milliseconds: 40));
          final f = face(t, s);
          got.add(f);
          closed = f == PetExpression.sleep ? closed + 1 : 0;
          longest = max(longest, closed);
        }
        expect(longest * 40, inInclusiveRange(800, 1000), reason: s);
        expect(
          got.where((x) => x == PetExpression.normal || x.name == 'blink'),
          isEmpty,
          reason: s,
        );
        await close(t);
      }
    });

    testWidgets('なでて戸惑う・困る・怒る：困り顔（怒り顔の絵がない子は困り顔）', (t) async {
      await show(t, partner: 'ashipo', moody: true);
      for (final r in [
        PatReaction.reluctant,
        PatReaction.troubled,
        PatReaction.crabby,
        PatReaction.angry,
      ]) {
        stage.halt();
        control.react(r);
        await t.pump();
        final shown = box
            .read(petAssetCatalogProvider)
            .requireValue
            .resolve('ashipo', GrowthStage.child, null, face(t, 'ashipo'));
        expect(shown.path, contains('troubled'), reason: r.name);
        await t.pump(const Duration(seconds: 4));
      }
      await close(t);
    });

    testWidgets('座る：笑顔でくつろぐ・まばたきする。絵は座ったまま', (t) async {
      for (final x in [PetExpression.happy, PetExpression.normal]) {
        await show(t, expression: x, made: true);
        final got = <PetExpression>{};
        // まばたきは偶然なので、出るまで（長くて 10 分相当）見る
        for (
          var i = 0;
          i < 90 * 25 || !got.contains(PetExpression.sitblink) && i < 600 * 25;
          i++
        ) {
          if (!stage.actor.acting) await dev(t, HomeMove.sit);
          await t.pump(const Duration(milliseconds: 40));
          if (stage.actor.sitting >= 0.5) got.add(face(t));
        }
        expect(got, {
          PetExpression.sit,
          PetExpression.sitblink,
          if (x == PetExpression.happy) PetExpression.sithappy,
        });
        await close(t);
      }
    });

    testWidgets('あくび：口をあけて → 目を閉じて → もどる。座っていれば、座ったまま', (t) async {
      for (final sit in [false, true]) {
        await show(t, made: true);
        if (sit) {
          await dev(t, HomeMove.sit);
          await seen(t, 1.5);
        }
        const d = Duration(milliseconds: 3400);
        expect(stage.stayDown(d), sit);
        control.idle(IdleMotion.yawn, hold: d);
        await t.pump();
        expect(face(t), sit ? PetExpression.sityawn : PetExpression.yawn);
        await t.pump(const Duration(seconds: 2));
        expect(face(t), sit ? PetExpression.sitblink : PetExpression.sleep);
        await t.pump(const Duration(milliseconds: 1500));
        expect(
          face(t),
          anyOf(
            sit ? PetExpression.sit : PetExpression.normal,
            sit ? PetExpression.sitblink : PetExpression.blink,
          ),
        );
        // あくびの途中でなでたら、すぐ反応する（あとから目を閉じない）
        control.idle(IdleMotion.yawn, hold: d);
        await t.pump(const Duration(milliseconds: 500));
        stage.halt();
        control.react(PatReaction.happy);
        await t.pump();
        expect(face(t), PetExpression.happy);
        await t.pump(const Duration(milliseconds: 1800));
        expect(face(t), PetExpression.happy);
        await close(t);
      }
    });

    testWidgets('座って おひるね：座ったまま目を閉じ、起きてから立つ', (t) async {
      await show(t, made: true);
      await dev(t, HomeMove.sit);
      await seen(t, 1.5);
      const d = Duration(seconds: 6);
      expect(stage.stayDown(d), isTrue);
      control.nap(d);
      await t.pump();
      for (var i = 0; i < 140; i++) {
        await t.pump(const Duration(milliseconds: 40));
        expect(face(t), PetExpression.sitblink);
      }
      await seen(t, 3);
      expect(face(t), PetExpression.normal);
      await close(t);
    });

    testWidgets('表情つきの絵がそろっていても、なでる・ごはんは立って反応する', (t) async {
      for (final what in [HomeMove.pace, HomeMove.sit]) {
        await show(t, expression: PetExpression.happy, made: true);
        await dev(t, what);
        await seen(t, 1.5);
        stage.halt();
        control.react(PatReaction.happy);
        await t.pump();
        expect(face(t), PetExpression.happy, reason: '$what → なでる');
        control.eat(control.celebrate);
        await t.pump();
        expect(face(t), PetExpression.eat);
        await close(t);
      }
    });

    testWidgets('距離のある子が来ている間は、ごきげんでも笑わない。帰ったら笑顔にもどる', (t) async {
      await show(t, expression: PetExpression.happy, made: true);
      await dev(t, VisitPlay.keepDistance);
      // お客さんが声をかけるところまで
      var spoke = false;
      final got = <PetExpression>{};
      for (var i = 0; i < 60 * 25 && stage.guestId != null; i++) {
        await t.pump(const Duration(milliseconds: 40));
        spoke |= find
            .textContaining(RegExp('こんにちは|とおりかかった'))
            .evaluate()
            .isNotEmpty;
        if (spoke && stage.guestId != null) got.add(face(t));
      }
      expect(spoke, isTrue);
      expect(stage.guestId, isNull);
      expect(got.where((x) => x.name.contains('happy')), isEmpty);
      await t.pump(const Duration(milliseconds: 200));
      stage.halt();
      // そのあと歩きだしても、笑った顔にもどる
      expect(
        (await seen(t, 8)).where((x) => x.name.contains('happy')),
        isNotEmpty,
      );
      await close(t);
    });

    testWidgets('裏・広告（active が false）：座っていても、舞台のコマ送りが止まる', (t) async {
      await show(t);
      await dev(t, HomeMove.sit);
      await seen(t, 1.5);
      expect(stage.ticking, isTrue);
      await show(t, active: false);
      expect(stage.ticking, isFalse);
      expect(stage.alive, isFalse);
      await show(t);
      await seen(t, 1);
      expect(stage.ticking, isTrue);
      await close(t);
    });

    testWidgets('絵がないすがた：これまでどおり、正面の絵だけで歩く。座らない', (t) async {
      await show(t, partner: 'ashipo');
      for (final m in [HomeMove.stroll, HomeMove.sit]) {
        await dev(t, m);
        final got = await seen(t, 4, species: 'ashipo');
        expect(got, {PetExpression.normal});
        expect(stage.actor.sitting, 0);
      }
      expect(stage.actor.u, isNot(0));
      await close(t);
    });

    testWidgets('遊びに来た わかどりも歩きの絵で来て、止まると正面を向く', (t) async {
      await show(t, partner: 'ashipo');
      await dev(t, VisitPlay.gaze);
      expect(
        await seen(t, 2.5),
        containsAll([PetExpression.walk, PetExpression.walk2]),
      );
      await seen(t, 3);
      expect(_moving, isNot(contains(face(t))));
      await close(t);
    });

    testWidgets('まばたき：絵のないおなかすいた顔のときも、する。食べている間はしない', (t) async {
      await show(t, expression: PetExpression.hungry);
      stage.halt();
      var blinked = false;
      for (var i = 0; i < 40 * 25 && !blinked; i++) {
        await t.pump(const Duration(milliseconds: 40));
        blinked = face(t) == PetExpression.blink;
      }
      expect(blinked, isTrue);
      await t.pump(const Duration(milliseconds: 160));
      expect(face(t), isNot(PetExpression.blink));
      await close(t);
    });
  });

  // 正式素材は Git に入れないので、手元にあるときだけ調べる
  const dir = 'assets/pets_final/sanpodori__child__base__';
  final ready = File('${dir}blink.webp').existsSync();
  testWidgets('素材：まばたきは目のほかが 1 画素も変わらない。どの絵も足もとが同じ高さ', skip: !ready, (t) async {
    await t.runAsync(() async {
      Future<List<int>> px(String x) async {
        final codec = await ui.instantiateImageCodec(
          File('$dir$x.webp').readAsBytesSync(),
        );
        final im = (await codec.getNextFrame()).image;
        expect((im.width, im.height), (512, 512));
        final d = await im.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        return d!.buffer.asUint8List();
      }

      int foot(List<int> p) {
        for (var y = 511; y >= 0; y--) {
          for (var x = 0; x < 512; x++) {
            if (p[(y * 512 + x) * 4 + 3] >= 128) return y;
          }
        }
        return -1;
      }

      final normal = await px('normal');
      final blink = await px('blink');
      var eyes = 0;
      for (var i = 0; i < normal.length; i += 4) {
        final same =
            normal[i] == blink[i] &&
            normal[i + 1] == blink[i + 1] &&
            normal[i + 2] == blink[i + 2] &&
            normal[i + 3] == blink[i + 3];
        if (same) continue;
        eyes++;
        final x = i ~/ 4 % 512, y = i ~/ 4 ~/ 512;
        expect(x, inInclusiveRange(170, 330));
        expect(y, inInclusiveRange(185, 240));
      }
      expect(eyes, greaterThan(1000));
      for (final x in ['walk', 'walk2', 'sit']) {
        expect(foot(await px(x)), foot(normal), reason: x);
      }
      // 合成した絵：顔のほかは、もとの絵と 1 画素も変わらない（顔が変わっても体がちらつかない）
      for (final (made, base, box) in const [
        ('yawn', 'normal', (166, 176, 334, 266)),
        ('walkhappy', 'walk', (236, 172, 371, 256)),
        ('walk2happy', 'walk2', (236, 172, 371, 256)),
        ('walkblink', 'walk', (236, 172, 371, 256)),
        ('walk2blink', 'walk2', (236, 172, 371, 256)),
        ('sithappy', 'sit', (163, 256, 337, 348)),
        ('sitblink', 'sit', (163, 256, 337, 348)),
        ('sityawn', 'sit', (163, 256, 337, 348)),
        ('sleepy', 'normal', (166, 166, 334, 266)),
        ('troubled', 'normal', (166, 166, 334, 266)),
        ('troubledblink', 'troubled', (166, 160, 334, 266)),
        ('walksleepy', 'walk', (236, 158, 371, 266)),
        ('walk2sleepy', 'walk2', (236, 158, 371, 266)),
        ('walktroubled', 'walk', (236, 158, 371, 266)),
        ('walk2troubled', 'walk2', (236, 158, 371, 266)),
        ('sitsleepy', 'sit', (163, 240, 337, 348)),
        ('sittroubled', 'sit', (163, 240, 337, 348)),
        ('sittroubledblink', 'sittroubled', (163, 240, 337, 348)),
      ]) {
        if (!File('$dir$made.webp').existsSync()) {
          fail('$made がない（python tool/pet_art.py faces）');
        }
        final a = await px(made), b = await px(base);
        var changed = 0;
        for (var i = 0; i < a.length; i += 4) {
          if (a[i + 3] != b[i + 3]) fail('$made：輪郭が変わっている');
          if (a[i] == b[i] && a[i + 1] == b[i + 1] && a[i + 2] == b[i + 2]) {
            continue;
          }
          if (a[i + 3] == 0) continue;
          changed++;
          final x = i ~/ 4 % 512, y = i ~/ 4 ~/ 512;
          if (x < box.$1 || x > box.$3 || y < box.$2 || y > box.$4) {
            fail('$made：顔のほかが変わっている（$x, $y）');
          }
        }
        expect(changed, greaterThan(600), reason: made);
      }
      // 歩きの 2 枚は、頭が同じ
      final a = await px('walk'), b = await px('walk2');
      for (var i = 0; i < 512 * 280 * 4; i++) {
        expect((a[i] - b[i]).abs(), lessThan(24));
      }
    });
  });
}
