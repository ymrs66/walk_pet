// Phase 6-8：何もしていないときに、ふと見せる表情（重み付けで選ぶ）。報告書129・130。
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/domain/pets/face_whim.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/home_life.dart';
import 'package:walk_pet/domain/pets/idle_talk.dart';
import 'package:walk_pet/domain/pets/mood.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/domain/pets/scene.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_sky.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_stage.dart';
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';
import 'package:walk_pet/presentation/widgets/pet2/pet_sprite.dart';

/// 笑ってよい機嫌・元気のない機嫌・何もしない機嫌
const _warm = [PetMood.normal, PetMood.good, PetMood.great, PetMood.stuffed];
const _low = [PetMood.hungry, PetMood.grumpy, PetMood.crabby, PetMood.sulking];
const _none = [PetMood.egg, PetMood.asleep, PetMood.sleepy, PetMood.waking];

Map<FaceWhim, int> _w(
  PetMood m, {
  Personality p = Personality.friendly,
  Closeness c = Closeness.friend,
  IdleTime t = IdleTime.day,
}) => FaceWhims.weights(mood: m, personality: p, closeness: c, time: t);

/// 出る割合（0〜1）
double _rate(Map<FaceWhim, int> w, bool Function(FaceWhim) test) {
  final all = w.values.fold(0, (a, b) => a + b);
  return w.entries.where((e) => test(e.key)).fold(0, (a, e) => a + e.value) /
      all;
}

void main() {
  group('決まり', () {
    void everywhere(void Function(PetMood, Map<FaceWhim, int>, String) f) {
      for (final m in PetMood.values) {
        for (final p in Personality.values) {
          for (final c in Closeness.values) {
            for (final t in IdleTime.values) {
              f(
                m,
                _w(m, p: p, c: c, t: t),
                '${m.name}・${p.name}・${c.name}・${t.name}',
              );
            }
          }
        }
      }
    }

    test('どの機嫌も、決めた 3 つの組のどれか 1 つに入る', () {
      expect([..._warm, ..._low, ..._none]..sort((a, b) => a.index - b.index), [
        ...PetMood.values,
      ]);
    });

    test('機嫌と矛盾する顔を選ばない（全部の組み合わせ）', () {
      everywhere((m, w, why) {
        for (final x in w.keys) {
          if (x.face == null) continue;
          expect(SceneCheck.faceConflict(m, x.face!), isNull, reason: why);
        }
        if (_none.contains(m)) expect(w, isEmpty, reason: why);
        if (m == PetMood.stuffed) {
          expect(w, isNot(contains(FaceWhim.delighted)), reason: why);
        }
      });
    });

    test('仲良し度が低いだけ・性格・時間帯だけでは、不満・怒りの顔にならない', () {
      everywhere((m, w, why) {
        if (_warm.contains(m)) {
          expect(w.keys.where((x) => x.cross), isEmpty, reason: why);
        }
      });
    });

    test('静かな時間が残る：表情を変えている時間は、どの状況でも 2 割まで', () {
      double mid(Duration a, Duration b) => (a + b).inMilliseconds / 2000;
      final hold = mid(FaceWhims.holdMin, FaceWhims.holdMax);
      final gap = mid(FaceWhims.gapMin, FaceWhims.gapMax);
      everywhere((m, w, why) {
        if (w.isEmpty) return;
        expect(w, contains(FaceWhim.stay), reason: why);
        final on = _rate(w, (x) => x != FaceWhim.stay) * hold / gap;
        expect(on, inInclusiveRange(0.02, 0.2), reason: '$why $w');
      });
    });

    test('どの状況でも、2 種類以上の変化がある（単調にならない）', () {
      everywhere((m, w, why) {
        if (_none.contains(m)) return;
        expect(w.length, greaterThanOrEqualTo(2), reason: '$why $w');
      });
    });

    test('仲良くなるほど笑顔がふえ、心配顔がへる', () {
      for (final p in Personality.values) {
        for (final m in [PetMood.normal, PetMood.good]) {
          var smile = -1.0, worry = 2.0;
          for (final c in Closeness.values) {
            final w = _w(m, p: p, c: c);
            final s = _rate(w, (x) => x.merry);
            final k = _rate(w, (x) => x == FaceWhim.worried);
            expect(s, greaterThan(smile), reason: '${p.name}・${c.name}');
            expect(k, lessThanOrEqualTo(worry), reason: '${p.name}・${c.name}');
            smile = s;
            worry = k;
          }
          expect(
            _rate(_w(m, p: p, c: Closeness.stranger), (x) {
              return x == FaceWhim.worried;
            }),
            greaterThan(0),
          );
        }
      }
    });

    test('機嫌がよいほど笑顔がふえる。悪いと笑わず、不満・怒りがふえる', () {
      double smile(PetMood m) => _rate(_w(m), (x) => x.merry);
      expect(smile(PetMood.good), greaterThan(smile(PetMood.normal)));
      for (final m in _low) {
        expect(smile(m), 0, reason: m.name);
      }
      // 怒る性格の子は、怒らない性格の子より怒り顔が多い。すねているときがいちばん多い
      double angry(PetMood m, Personality p) =>
          _rate(_w(m, p: p), (x) => x == FaceWhim.angry);
      for (final m in [PetMood.grumpy, PetMood.crabby, PetMood.sulking]) {
        expect(
          angry(m, Personality.cool),
          greaterThan(angry(m, Personality.friendly)),
        );
      }
      expect(angry(PetMood.hungry, Personality.cool), 0, reason: '空腹で怒らない');
      expect(
        angry(PetMood.sulking, Personality.cool),
        greaterThan(angry(PetMood.grumpy, Personality.cool)),
      );
      expect(
        angry(PetMood.sulking, Personality.cool),
        lessThan(0.3),
        reason: 'ずっと怒った顔にしない',
      );
    });

    test('とてもごきげん・満腹：ふだんは微笑み。喜び・大喜びは、ときどき。満腹は眠そうな顔が多い', () {
      expect(PetMood.great.expression, PetExpression.smile);
      expect(PetMood.stuffed.expression, PetExpression.smile);
      everywhere((m, w, why) {
        if (m != PetMood.great && m != PetMood.stuffed) return;
        expect(w, isNot(contains(FaceWhim.smile)), reason: 'ふだんと同じ顔を選ばない');
        final joy = _rate(w, (x) => x.merry);
        // 表情を変える 1 回（平均 21 秒に 1 回・4.5 秒）のうち、喜ぶのは 6 割まで
        expect(joy, lessThanOrEqualTo(0.6), reason: '$why $w');
        if (m == PetMood.stuffed) {
          expect(
            w[FaceWhim.sleepy]!,
            greaterThanOrEqualTo(w[FaceWhim.happy] ?? 0),
            reason: '$why $w',
          );
        }
      });
      for (final p in Personality.values) {
        double joy(Closeness c) =>
            _rate(_w(PetMood.great, p: p, c: c), (x) => x.merry);
        expect(joy(Closeness.stranger), greaterThan(0), reason: p.name);
        expect(
          joy(Closeness.bestFriend),
          greaterThan(joy(Closeness.stranger)),
          reason: p.name,
        );
      }
    });

    test('機嫌がなおったとき・そばへ来たとき：ふだんの微笑みと同じ顔にしない', () {
      expect(FaceWhims.relief(PetMood.normal), FaceWhim.smile);
      expect(FaceWhims.relief(PetMood.great), FaceWhim.happy);
      for (final m in _warm) {
        expect(FaceWhims.onArrive(m, Closeness.warming), isNull);
        expect(FaceWhims.onArrive(m, Closeness.bestFriend), FaceWhim.happy);
      }
      for (final m in [..._low, ..._none]) {
        expect(FaceWhims.onArrive(m, Closeness.bestFriend), isNull);
      }
    });

    test('夜は眠そうになり、大喜びはしない', () {
      for (final m in _warm) {
        final d = _w(m, c: Closeness.bestFriend);
        final n = _w(m, c: Closeness.bestFriend, t: IdleTime.night);
        bool sleepy(FaceWhim x) => x == FaceWhim.sleepy;
        expect(_rate(n, sleepy), greaterThan(_rate(d, sleepy)));
        expect(n, isNot(contains(FaceWhim.delighted)));
      }
    });

    test('「そのまま」は 4 回まで。にこにこ以外は、同じ顔を続けない', () {
      final r = Random(11);
      for (final m in [..._warm, ..._low]) {
        for (final c in Closeness.values) {
          FaceWhim? last;
          var stays = 0;
          for (var i = 0; i < 2000; i++) {
            final x = FaceWhims.pick(
              r,
              mood: m,
              personality: Personality.cool,
              closeness: c,
              time: IdleTime.day,
              last: last,
              stays: stays,
            );
            if (x == FaceWhim.stay) {
              stays++;
              expect(stays, lessThanOrEqualTo(FaceWhims.maxStays));
              continue;
            }
            if (x != FaceWhim.smile && _w(m, p: Personality.cool).length > 2) {
              expect(x, isNot(last), reason: m.name);
            }
            stays = 0;
            last = x;
          }
        }
      }
    });

    test('寝ている・眠い・たまごでは、何も選ばない', () {
      for (final m in _none) {
        expect(
          FaceWhims.pick(
            Random(1),
            mood: m,
            personality: Personality.friendly,
            closeness: Closeness.bestFriend,
            time: IdleTime.day,
            stays: 9,
          ),
          FaceWhim.stay,
        );
      }
    });

    test('機嫌がなおったときだけ、すぐ笑う', () {
      expect(FaceWhims.recovered(PetMood.hungry, PetMood.good), isTrue);
      expect(FaceWhims.recovered(PetMood.sulking, PetMood.normal), isTrue);
      expect(FaceWhims.recovered(PetMood.normal, PetMood.good), isFalse);
      expect(FaceWhims.recovered(PetMood.sulking, PetMood.hungry), isFalse);
      expect(FaceWhims.recovered(PetMood.asleep, PetMood.normal), isFalse);
    });
  });

  group('画面', () {
    late HomeStageController stage;
    late LivelyPetController control;
    late SharedPreferences prefs;
    late ProviderContainer box;
    var quiet = true;

    setUp(() async {
      stage = HomeStageController();
      control = LivelyPetController();
      quiet = true;
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    Future<void> show(
      WidgetTester t, {
      PetMood mood = PetMood.normal,
      int affinity = 40,
      bool act = true,
      Set<PetExpression> without = const {},
    }) async {
      final pet = PetGrowth(
        id: '1',
        speciesId: 'sanpodori',
        name: 'わか',
        stage: GrowthStage.child,
        branch: null,
        energy: 40000,
        affinity: affinity,
        stageSeen: GrowthStage.child,
        isPartner: true,
        form: 'normal',
        createdAt: '2026-12-01',
      );
      final catalog = PetAssetCatalog([
        for (final x in PetExpression.values)
          if (!without.contains(x))
            PetAssetEntry(
              file: 'x/${x.name}.webp',
              expression: x.name,
              status: 'final',
              species: 'sanpodori',
              stage: 'child',
              branch: 'base',
            ),
      ]);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            petAssetCatalogProvider.overrideWith((ref) => catalog),
            petsProvider.overrideWith((ref) => [pet]),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 250,
                child: HomeStage(
                  controller: stage,
                  sky: HomeSkyController(),
                  petControl: control,
                  pet: pet,
                  mood: mood,
                  expression: mood.expression,
                  sleeping: mood == PetMood.asleep,
                  drowsy: () => false,
                  size: 200,
                  phase: DayPhase.day,
                  active: true,
                  canAct: () => act,
                  quiet: () => quiet,
                  onPat: () {},
                  onCall: () {},
                  onSay: (_) {},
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

    PetExpression face(WidgetTester t) =>
        t.widget<PetSprite>(find.byType(PetSprite).first).expression;
    Future<void> dev(WidgetTester t, Object what) async {
      box
          .read(homeLifeDevProvider.notifier)
          .update((r) => HomeLifeDevRequest((r?.seq ?? 0) + 1, what));
      await t.pump();
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 6));
    }

    /// [seconds] のあいだ、0.1 秒ごとに見る
    Future<void> watch(
      WidgetTester t,
      double seconds,
      void Function() f,
    ) async {
      for (var i = 0; i < seconds * 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
        f();
      }
    }

    testWidgets('眺めているだけで表情が変わり、数秒で元にもどる。静かな時間のほうが長い', (t) async {
      await show(t, affinity: 90);
      var on = 0, off = 0, long = 0, now = 0;
      final got = <PetExpression>{};
      await watch(t, 900, () {
        final x = control.whimFace;
        if (x == null) {
          off++;
          now = 0;
        } else {
          on++;
          got.add(x);
          long = max(long, ++now);
        }
      });
      expect(got, contains(PetExpression.smile));
      expect(got.length, greaterThanOrEqualTo(2));
      expect(got.any((x) => x.name.contains('sulky')), isFalse);
      expect(off, greaterThan(on * 2), reason: '静か $off・表情 $on');
      expect(on, greaterThan(150), reason: '15 分で 15 秒以上');
      expect(long, lessThanOrEqualTo(62), reason: '1 回は 6 秒まで');
      await close(t);
    });

    testWidgets('とてもごきげん・満腹：笑顔を出しっぱなしにしない。微笑みが主で、喜び・眠そうはときどき', (t) async {
      for (final m in [PetMood.great, PetMood.stuffed]) {
        await show(t, mood: m, affinity: 60);
        final n = <String, int>{};
        var same = 0, longest = 0;
        String? last;
        await watch(t, 1800, () {
          final x = face(t).name;
          final k = x.endsWith('smile')
              ? '微笑み'
              : x.endsWith('happy') || x.endsWith('delighted')
              ? '喜び'
              : x.endsWith('sleepy')
              ? '眠そう'
              : 'ふつう';
          n[k] = (n[k] ?? 0) + 1;
          same = k == last ? same + 1 : 0;
          last = k;
          if (k != 'ふつう') longest = max(longest, same);
        });
        final all = n.values.fold(0, (a, b) => a + b);
        double part(String k) => (n[k] ?? 0) / all;
        expect(part('微笑み'), inInclusiveRange(0.35, 0.8), reason: '$m $n');
        expect(part('喜び'), inInclusiveRange(0.005, 0.2), reason: '$m $n');
        expect(part('ふつう'), greaterThan(0.1), reason: '$m $n');
        expect(longest, lessThan(1200), reason: '2 分より長く、同じ笑顔のままにしない');
        if (m == PetMood.stuffed) {
          expect(part('眠そう'), greaterThan(0.01), reason: '$n');
        }
        await close(t);
      }
    });

    testWidgets('元気のない機嫌：笑わない。ふだんの顔は、不満・困り顔', (t) async {
      for (final m in _low) {
        await show(t, mood: m);
        final got = <PetExpression>{};
        await watch(t, 400, () {
          if (control.whimFace case final x?) got.add(x);
          expect(FaceWhims.isMerry(face(t)), isFalse, reason: m.name);
        });
        expect(got, isNotEmpty, reason: m.name);
        for (final x in got) {
          expect(SceneCheck.faceConflict(m, x), isNull);
        }
        await close(t);
      }
    });

    testWidgets('歩いても座っても、その気持ちの顔で。体の形は変わらない', (t) async {
      for (final (w, name) in [
        (FaceWhim.smile, 'smile'),
        (FaceWhim.worried, 'troubled'),
      ]) {
        await show(t);
        await dev(t, HomeMove.stroll);
        for (var i = 0; i < 60 && !stage.actor.stepping; i++) {
          await t.pump(const Duration(milliseconds: 40));
        }
        await dev(t, w);
        expect(face(t).name, matches('^walk2?$name\$'));
        stage.halt();
        await t.pump(const Duration(seconds: 8));
        await dev(t, HomeMove.sit);
        for (var i = 0; i < 60 && stage.actor.sitting < 1; i++) {
          await t.pump(const Duration(milliseconds: 40));
        }
        await dev(t, w);
        expect(face(t).name, 'sit$name');
        await close(t);
      }
    });

    testWidgets('なでる・ごはん・おひるね・ひとことは、ふとした表情より先。あとに残らない', (t) async {
      await show(t);
      stage.halt();
      await dev(t, FaceWhim.worried);
      expect(face(t), PetExpression.troubled);
      control.react(PatReaction.happy);
      await t.pump();
      expect(face(t), PetExpression.happy);
      // 反応の最中は、始まらない
      await dev(t, FaceWhim.worried);
      expect((face(t), control.whimFace), (PetExpression.happy, null));
      await t.pump(const Duration(seconds: 8));

      await dev(t, FaceWhim.smile);
      control.eat(control.celebrate);
      await t.pump();
      expect((face(t), control.whimFace), (PetExpression.eat, null));
      await t.pump(const Duration(seconds: 8));

      await dev(t, FaceWhim.worried);
      control.nap(const Duration(seconds: 3));
      await t.pump();
      expect((face(t), control.whimFace), (PetExpression.sleep, null));
      await t.pump(const Duration(seconds: 8));

      await dev(t, FaceWhim.smile);
      control.dropWhim(); // ひとことの始まり
      await t.pump();
      expect(control.whimFace, isNull);
      await close(t);
    });

    testWidgets('ひとことの間・操作の直後は、ふとした表情をはさまない', (t) async {
      quiet = false;
      await show(t, affinity: 90);
      await watch(t, 300, () => expect(control.whimFace, isNull));
      await close(t);
      quiet = true;
      await show(t, affinity: 90, act: false);
      await watch(t, 300, () => expect(control.whimFace, isNull));
      await close(t);
    });

    testWidgets('寝ている・眠い：何も割りこまない', (t) async {
      for (final m in [PetMood.asleep, PetMood.sleepy, PetMood.waking]) {
        await show(t, mood: m);
        await watch(t, 300, () => expect(control.whimFace, isNull));
        await close(t);
      }
    });

    testWidgets('機嫌がなおったら、にこっとして、ふつうにもどる', (t) async {
      for (final m in [PetMood.hungry, PetMood.sulking]) {
        await show(t, mood: m);
        stage.halt();
        await show(t);
        expect(face(t), isNot(m.expression), reason: '前の顔を残さない');
        var smiled = false;
        for (var i = 0; i < 60 && !smiled; i++) {
          await t.pump(const Duration(milliseconds: 100));
          smiled = control.whimFace == PetExpression.smile;
        }
        expect(smiled, isTrue, reason: m.name);
        await t.pump(FaceWhims.holdMax);
        await t.pump();
        expect(control.whimFace, isNull);
        await close(t);
      }
    });

    testWidgets('機嫌が悪くなったら、笑顔をすぐやめる', (t) async {
      await show(t);
      await dev(t, FaceWhim.smile);
      expect(control.whimFace, PetExpression.smile);
      await show(t, mood: PetMood.grumpy);
      expect(control.whimFace, isNull);
      expect(face(t).name, contains('sulky'));
      await close(t);
    });

    testWidgets('絵がないとき：いちばん近い気持ちの絵。それもなければ、何もしない', (t) async {
      final few = {
        for (final x in PetExpression.values)
          if (!{
            PetExpression.normal,
            PetExpression.happy,
            PetExpression.eat,
            PetExpression.sleep,
          }.contains(x))
            x,
      };
      await show(t, without: few);
      await dev(t, FaceWhim.smile);
      expect(control.whimFace, PetExpression.smile);
      final catalog = box.read(petAssetCatalogProvider).requireValue;
      expect(
        catalog.resolve('sanpodori', GrowthStage.child, null, face(t)).path,
        contains('happy'),
      );
      await t.pump(const Duration(seconds: 7));
      for (final w in [FaceWhim.worried, FaceWhim.sulky, FaceWhim.sleepy]) {
        await dev(t, w);
        expect(control.whimFace, isNull, reason: w.name);
        expect(face(t), PetExpression.normal);
      }
      await close(t);
    });
  });
}
