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
  energy: 40000,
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
      for (final x in [PetExpression.happy, PetExpression.satisfied]) {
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
      // 歩きの 2 枚は、頭が同じ
      final a = await px('walk'), b = await px('walk2');
      for (var i = 0; i < 512 * 280 * 4; i++) {
        expect((a[i] - b[i]).abs(), lessThan(24));
      }
    });
  });
}
