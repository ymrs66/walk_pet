// Phase 6-6：ホームの暮らし（画面）。歩く・しぐさ・背景の生き物・仲間の訪問（報告書123）。
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/home_life.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_actor.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_sky.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_stage.dart';
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

PetGrowth pet(
  String id,
  String species, {
  GrowthStage stage = GrowthStage.child,
  int affinity = 40,
  bool partner = false,
}) => PetGrowth(
  id: id,
  speciesId: species,
  name: 'なまえ$id',
  stage: stage,
  branch: null,
  energy: 10000,
  affinity: affinity,
  stageSeen: stage,
  isPartner: partner,
  form: 'normal',
  createdAt: '2026-12-01',
);

void main() {
  const w = 360.0, size = 200.0;
  late HomeStageController stage;
  late HomeSkyController sky;
  late LivelyPetController control;
  late List<String> said;
  late int pats, calls;
  late bool canAct;
  late SharedPreferences prefs;
  final petsP = StateProvider<List<PetGrowth>>((ref) => const []);

  setUp(() async {
    stage = HomeStageController();
    sky = HomeSkyController();
    control = LivelyPetController();
    said = [];
    pats = calls = 0;
    canAct = true;
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  late ProviderContainer box;
  Future<void> show(
    WidgetTester t, {
    List<PetGrowth>? pets,
    bool active = true,
    bool sleeping = false,
    bool reduced = false,
    DayPhase phase = DayPhase.day,
    double width = w,
  }) async {
    final list =
        pets ?? [pet('1', 'sanpodori', partner: true), pet('2', 'ashipo')];
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          petsProvider.overrideWith((ref) => ref.watch(petsP)),
          petsP.overrideWith((ref) => list),
        ],
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  height: size * 1.25,
                  child: HomeStage(
                    controller: stage,
                    sky: sky,
                    petControl: control,
                    pet: list.firstWhere((p) => p.isPartner),
                    expression: PetExpression.normal,
                    sleeping: sleeping,
                    drowsy: () => false,
                    size: size,
                    phase: phase,
                    active: active,
                    canAct: () => canAct,
                    onPat: () => pats++,
                    onCall: () => calls++,
                    onSay: said.add,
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
  }

  Future<void> run(WidgetTester t, double seconds) async {
    for (var i = 0; i < seconds * 25; i++) {
      await t.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> dev(WidgetTester t, Object what) async {
    box
        .read(homeLifeDevProvider.notifier)
        .update((r) => HomeLifeDevRequest((r?.seq ?? 0) + 1, what));
    await t.pump();
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    // タイマーが残っていれば、ここでテストが失敗する
    await t.pump(const Duration(minutes: 6));
  }

  testWidgets('しばらく見ていると歩く。画面からはみ出さず、足もとの高さは地面のまま', (t) async {
    await show(t, pets: [pet('1', 'ashipo', partner: true)]);
    final us = <double>{};
    // 行動はくじ引きなので、たまたま動かない回がつづいても足りる長さで見る
    for (var i = 0; i < 180; i++) {
      await run(t, 1);
      us.add((stage.actor.u * 10).round() / 10);
      final body = t.getRect(find.byKey(const Key('pet-body')));
      expect(body.left, greaterThanOrEqualTo(-1));
      expect(body.right, lessThanOrEqualTo(w + 1));
      // 奥へ行っても、地面の上（足もとは大きさの 7% ぶんまでしか上がらない）
      expect(body.bottom, closeTo(size * 1.25, size * 0.09));
    }
    expect(us.length, greaterThan(4), reason: 'いろいろな場所へ行く');
    expect(said, isEmpty, reason: '歩く・しぐさでは、しゃべらない');
    await close(t);
  });

  testWidgets('何も動いていないときは、舞台のコマ送りを止める', (t) async {
    await show(t);
    await run(t, 1);
    expect(stage.ticking, isFalse);
    await dev(t, HomeMove.stroll);
    await t.pump(const Duration(milliseconds: 40));
    expect(stage.ticking, isTrue);
    for (var i = 0; i < 12 && stage.ticking; i++) {
      await run(t, 1);
    }
    expect(stage.ticking, isFalse);
    await close(t);
  });

  testWidgets('地面をタップ：近づいてくる。なでたことにはならない', (t) async {
    await show(t);
    await t.tapAt(const Offset(w - 12, size * 1.25 - 20));
    await run(t, 4);
    expect((calls, pats), (1, 0));
    expect(stage.actor.u, greaterThan(0.9));
    // 歩いたあとの体も、さわれる（元の場所は地面になる）
    await t.tap(find.byKey(const Key('pet-body')));
    await t.pump();
    expect(pats, 1);
    await close(t);
  });

  testWidgets('移動のとちゅうでもペットをタップできる。操作があれば、その場で止まる', (t) async {
    await show(t);
    await dev(t, HomeMove.dash);
    await run(t, 2.4);
    expect(stage.actor.walking, isTrue);
    await t.tap(find.byKey(const Key('pet-body')));
    stage.halt(); // ホームは、なでた反応の前に止める
    await t.pump();
    expect(pats, 1);
    final u = stage.actor.u;
    await run(t, 1);
    expect(stage.actor.u, closeTo(u, 0.001));
    await close(t);
  });

  testWidgets('寝ている間：歩かない・しぐさもしない・呼んでも起こさない', (t) async {
    await show(
      t,
      sleeping: true,
      phase: DayPhase.night,
      pets: [pet('1', 'sanpodori', partner: true)],
    );
    for (var i = 0; i < 60; i++) {
      await run(t, 1);
      expect((stage.actor.u, stage.actor.acting), (0, false));
    }
    await t.tapAt(const Offset(10, size * 1.25 - 20));
    await run(t, 2);
    expect(stage.actor.u, 0);
    await close(t);
  });

  testWidgets('ほかのタブ・裏・広告（active が false）：タイマーもコマ送りも止まる', (t) async {
    await show(t);
    await dev(t, HomeMove.stroll);
    await run(t, 0.5);
    await show(t, active: false);
    expect((stage.ticking, stage.alive), (false, false));
    final u = stage.actor.u;
    await t.pump(const Duration(minutes: 5));
    expect(stage.actor.u, u);
    expect((stage.guestId, stage.critter), (null, null));
    await show(t);
    expect(stage.alive, isTrue);
    await close(t);
  });

  testWidgets('操作の直後・ダイアログの間（canAct が false）は、自分から動かない', (t) async {
    await show(t);
    canAct = false;
    for (var i = 0; i < 120; i++) {
      await run(t, 1);
    }
    expect((stage.actor.u, stage.guestId, stage.critter), (0, null, null));
    await close(t);
  });

  testWidgets('動きを減らす設定：歩かない・生き物も出ない。仲間は、その場に現れて帰る', (t) async {
    await show(t, reduced: true);
    await t.tapAt(const Offset(10, size * 1.25 - 20));
    await run(t, 40);
    expect((stage.actor.u, stage.critter), (0, null));
    await dev(t, 'visit');
    await run(t, 1);
    expect(stage.guestId, '2');
    final at = t.getTopLeft(find.byKey(const Key('home-guest')));
    await run(t, 3);
    expect(t.getTopLeft(find.byKey(const Key('home-guest'))), at);
    // 帰ったことを見たら終わる（帰ったあと、くじで次の訪問がすぐ始まることがまれにある）
    for (var i = 0; i < 100 && stage.guestId != null; i++) {
      await run(t, 0.1);
    }
    expect(stage.guestId, isNull);
    await close(t);
  });

  testWidgets('たまご：歩かない', (t) async {
    await show(
      t,
      pets: [pet('1', 'sanpodori', stage: GrowthStage.egg, partner: true)],
    );
    await t.tapAt(const Offset(10, size * 1.25 - 20));
    await run(t, 45);
    expect(stage.actor.u, 0);
    await close(t);
  });

  for (final c in Critter.values) {
    testWidgets('背景：${c.name} が来て、反応して、いなくなる', (t) async {
      for (final s in ['sanpodori', 'arukinoko']) {
        await show(t, pets: [pet('1', s, partner: true)]);
        await dev(t, c);
        if (c != Critter.shootingStar) expect(stage.critter, c);
        expect(stage.actor.acting, isTrue);
        await run(t, 17);
        expect(stage.critter, isNot(c), reason: 'ずっとは いない');
        expect(t.takeException(), isNull);
        await close(t);
      }
    });
  }

  for (final p in VisitPlay.values) {
    testWidgets('訪問：${p.name}。1 匹だけ来て、一緒にすごして、帰る', (t) async {
      for (final other in ['ashipo', 'arukinoko']) {
        await show(
          t,
          pets: [pet('1', 'sanpodori', partner: true), pet('2', other)],
        );
        await dev(t, p);
        expect((stage.guestId, stage.play), ('2', p));
        // 画面の外から歩いてくる
        expect(
          t.getCenter(find.byKey(const Key('home-guest'))).dx,
          anyOf(lessThan(0), greaterThan(w)),
        );
        await run(t, 9);
        expect(find.byType(LivelyPet), findsNWidgets(2));
        expect(said, hasLength(1), reason: 'パートナーのひとことは 1 回だけ');
        var left = 0;
        while (stage.guestId != null && left++ < 60) {
          final g = t.getRect(
            find.descendant(
              of: find.byKey(const Key('home-guest')),
              matching: find.byKey(const Key('pet-body')),
            ),
          );
          expect(g.bottom, closeTo(size * 1.25, size * 0.09));
          await run(t, 1);
        }
        expect(stage.guestId, isNull, reason: '1 分以内に帰る');
        await t.pump();
        expect(find.byType(LivelyPet), findsOneWidget);
        expect(t.takeException(), isNull);
        await close(t);
        said.clear();
      }
    });
  }

  testWidgets('訪問中にお客さんがいなくなる：すぐ帰る（同じ子が 2 匹見えない）', (t) async {
    await show(t);
    await dev(t, VisitPlay.gaze);
    await run(t, 3);
    expect(stage.guestId, '2');
    // Ver.2.1：おさんぽ相棒になっても、ホームで見ている子が別なら、遊びに来ていてよい
    box.read(petsP.notifier).state = [
      pet('1', 'sanpodori'),
      pet('2', 'ashipo', partner: true),
    ];
    await t.pump();
    await t.pump();
    expect(stage.guestId, '2');
    // いなくなった（島へ送り出した など）
    box.read(petsP.notifier).state = [pet('1', 'sanpodori', partner: true)];
    await t.pump();
    await t.pump();
    expect(stage.guestId, isNull);
    await close(t);
  });

  testWidgets('ほかの子がいない・たまごだけ：だれも来ない', (t) async {
    await show(
      t,
      pets: [
        pet('1', 'sanpodori', partner: true),
        pet('2', 'ashipo', stage: GrowthStage.egg),
      ],
    );
    await dev(t, 'visit');
    expect(stage.guestId, isNull);
    await close(t);
  });

  testWidgets('お客さんをタップ：よろこぶだけ（なでた数にも、地面のタップにもならない）', (t) async {
    await show(t);
    await dev(t, VisitPlay.gaze);
    await run(t, 4);
    await t.tap(
      find.descendant(
        of: find.byKey(const Key('home-guest')),
        matching: find.byKey(const Key('pet-body')),
      ),
      warnIfMissed: false,
    );
    expect((pats, calls), (0, 0));
    await close(t);
  });

  testWidgets('幅 320・いちばん大きい体でも、2 匹が画面に収まる', (t) async {
    await show(
      t,
      width: 320,
      pets: [pet('1', 'ashipo', partner: true), pet('2', 'ashipo')],
    );
    await dev(t, VisitPlay.gaze);
    await run(t, 6);
    for (final e in find.byKey(const Key('pet-body')).evaluate()) {
      final r = t.getRect(find.byElementPredicate((x) => x == e));
      expect(r.left, greaterThanOrEqualTo(-2));
      expect(r.right, lessThanOrEqualTo(322));
    }
    await close(t);
  });

  testWidgets('雲：1 つ流れたら、しばらく動かない。動きを減らす設定では出さない', (t) async {
    Widget sky0({bool reduced = false, bool active = true}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: HomeSky(
          controller: sky,
          phase: DayPhase.day,
          active: active,
          top: 40,
          bottom: 120,
        ),
      ),
    );
    await t.pumpWidget(sky0());
    await t.pump(const Duration(seconds: 9));
    expect(sky.moving, isTrue);
    await t.pumpWidget(sky0(active: false));
    expect(sky.moving, isFalse);
    await t.pumpWidget(sky0(reduced: true));
    await t.pump(const Duration(minutes: 2));
    expect(sky.moving, isFalse);
    await close(t);
  });

  test('歩き：足ぶみのたびに地面に着き、止まったら足もとは 0 にもどる', () {
    for (final s in IdleStyle.values) {
      final a = HomeActor()..setPace(0.5, 2.4);
      a.run(const [WalkTo(1)]);
      var landed = 0, highest = 0.0;
      for (var i = 0; i < 400 && a.busy; i++) {
        a.tick(1 / 60);
        final dy = a.pose(s, 200).dy;
        expect(dy, lessThanOrEqualTo(0), reason: '地面にめりこまない');
        highest = min(highest, dy);
        if (dy > -1) landed++;
      }
      expect(a.u, 1);
      expect(a.busy, isFalse);
      expect(a.pose(s, 200).dy, 0);
      expect(landed, greaterThanOrEqualTo(6));
      expect(highest, greaterThan(-200 * 0.08));
    }
  });
}
