// Ver.2.1 Step 2：ゆめのすがた（変身中）の表情・動き（報告書 175・177）。
// - 正式素材は、届いた表情から使う。まだない表情は、近い表情 → ふつうの絵。落ちない・消えない
// - キャラクターごとに切り替わる。仮の「うれしい顔・おなかすいた顔」（別の人物）は、どの段階でも出ない
// - 動きの癖は変身のすがたに合わせる。変身・もとにもどるとき、まばたき・ふとした表情を持ち越さない
// - 食べた・なでた反応は、変身をまたいでも続く
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/domain/pets/gift_taste.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/presentation/screens/island/gift_reaction.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_actor.dart';
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';
import 'package:walk_pet/presentation/widgets/pet2/pet_sprite.dart';

const _x = PetExpression.values;

PetAssetEntry _art(String form, PetExpression x, {bool isFinal = true}) =>
    PetAssetEntry(
      file: '${isFinal ? 'final' : 'proto'}/${form}__${x.name}.webp',
      expression: x.name,
      status: isFinal ? 'final' : 'prototype',
      form: form,
    );

/// いまアプリに入っている仮素材と同じ組（小人は眠りの絵がない）
final _proto = [
  for (final f in ['fairy', 'werewolf', 'dwarf'])
    for (final x in [
      PetExpression.normal,
      PetExpression.happy,
      PetExpression.hungry,
      if (f != 'dwarf') PetExpression.sleep,
    ])
      _art(f, x, isFinal: false),
];

/// 制作を依頼した組（第 1 段階）
const _first = [
  PetExpression.normal,
  PetExpression.blink,
  PetExpression.smile,
  PetExpression.happy,
  PetExpression.delighted,
  PetExpression.eat,
  PetExpression.sleepy,
  PetExpression.sleep,
  PetExpression.troubled,
  PetExpression.sulky,
  PetExpression.angry,
];

PetAssetCatalog _with(Map<String, List<PetExpression>> finals) =>
    PetAssetCatalog.merged(_proto, [
      for (final e in finals.entries)
        for (final x in e.value) _art(e.key, x),
    ]);

PetGrowth _pet(String form, {String id = 'a'}) => PetGrowth(
  id: id,
  speciesId: 'sanpodori',
  name: id,
  stage: GrowthStage.child,
  branch: null,
  energy: 0,
  affinity: 0,
  stageSeen: GrowthStage.child,
  isPartner: true,
  form: form,
  createdAt: '2026-12-01',
);

void main() {
  group('絵の選び方', () {
    test('正式素材がないとき：いままでどおり（ふつう・眠りだけ）', () {
      final c = _with({});
      for (final f in DreamForm.all) {
        for (final x in _x) {
          final i = c.resolveForm(f.id, x);
          expect(i.path, isNot(contains('happy')), reason: '${f.id} $x');
          expect(i.path, isNot(contains('hungry')), reason: '${f.id} $x');
          final sleeps = x == PetExpression.sleep || x == PetExpression.yawn;
          expect(
            i.path,
            sleeps && f.id != 'dwarf'
                ? 'proto/${f.id}__sleep.webp'
                : 'proto/${f.id}__normal.webp',
            reason: '${f.id} $x',
          );
        }
      }
    });

    test('第 1 段階がそろったすがた：届いた表情を出し、ない表情は近い絵。仮の絵は出ない', () {
      final c = _with({'fairy': _first});
      for (final x in _first) {
        final i = c.resolveForm('fairy', x);
        expect(i.path, 'final/fairy__${x.name}.webp');
        expect(i.match, PetImageMatch.exact);
        expect(i.prototype, isFalse);
        expect(
          c.has('sanpodori', GrowthStage.child, null, x, form: 'fairy'),
          isTrue,
        );
      }
      for (final (x, near) in [
        (PetExpression.shy, 'happy'),
        (PetExpression.hungry, 'troubled'),
        (PetExpression.satisfied, 'happy'),
        (PetExpression.yawn, 'sleep'),
        (PetExpression.surprised, 'normal'),
        (PetExpression.walk, 'normal'),
        (PetExpression.sit, 'normal'),
      ]) {
        expect(
          c.resolveForm('fairy', x).path,
          'final/fairy__$near.webp',
          reason: x.name,
        );
        expect(
          c.has('sanpodori', GrowthStage.child, null, x, form: 'fairy'),
          isFalse,
          reason: x.name,
        );
      }
      // ほかの 2 人は、いままでのまま
      expect(
        c.resolveForm('werewolf', PetExpression.happy).path,
        'proto/werewolf__normal.webp',
      );
    });

    test('どの順番で何枚届いても：必ず絵が出る・別の人物の仮の絵は出ない', () {
      for (final f in DreamForm.all) {
        for (var n = 0; n <= _first.length; n++) {
          for (final order in [_first, _first.reversed.toList()]) {
            final got = order.take(n).toList();
            final c = _with({f.id: got});
            for (final x in _x) {
              final i = c.resolveForm(f.id, x);
              final why = '${f.id} $n枚 ${x.name}';
              expect(i.match, isNot(PetImageMatch.none), reason: why);
              expect(i.path, contains('/${f.id}__'), reason: why);
              expect(i.path, isNot('proto/${f.id}__happy.webp'), reason: why);
              expect(i.path, isNot('proto/${f.id}__hungry.webp'), reason: why);
              // ふつうの絵が届くまでは、届いた絵を使わずに待つ（混ざらない）
              if (!got.contains(PetExpression.normal)) {
                expect(i.path, startsWith('proto/'), reason: why);
              }
            }
          }
        }
      }
    });

    test('眠り：届くまでは、目を閉じた絵で代わりにする（目を開けて眠らない）', () {
      String? sleep(List<PetExpression> got, [String form = 'fairy']) =>
          _with({form: got}).resolveForm(form, PetExpression.sleep).path;
      expect(sleep([PetExpression.normal]), 'proto/fairy__sleep.webp');
      expect(
        sleep([PetExpression.normal, PetExpression.blink]),
        'final/fairy__blink.webp',
      );
      expect(sleep(_first), 'final/fairy__sleep.webp');
      expect(
        sleep([PetExpression.normal], 'dwarf'),
        'final/dwarf__normal.webp',
        reason: '小人には仮の眠りの絵もない',
      );
    });

    test('ふつうのペットの選び方は変わらない（仮の眠りの絵を残さない）', () {
      PetAssetEntry e(PetExpression x, String status) => PetAssetEntry(
        file: '$status/${x.name}.webp',
        expression: x.name,
        status: status,
        species: 'sanpodori',
        stage: 'child',
        branch: 'base',
      );
      final c = PetAssetCatalog.merged(
        [e(PetExpression.normal, 'proto'), e(PetExpression.sleep, 'proto')],
        [e(PetExpression.normal, 'final')],
      );
      expect(
        c
            .resolve('sanpodori', GrowthStage.child, null, PetExpression.sleep)
            .path,
        'final/normal.webp',
      );
    });
  });

  test('動きの癖：変身中はそのすがた、もどれば種族', () {
    expect(DreamForm.idleOf('sanpodori', 'fairy'), IdleStyle.float);
    expect(DreamForm.idleOf('sanpodori', 'werewolf'), IdleStyle.sway);
    expect(DreamForm.idleOf('sanpodori', 'dwarf'), IdleStyle.waddle);
    for (final s in SpeciesCatalog.all) {
      expect(DreamForm.idleOf(s.id, 'normal'), s.idle);
      expect(DreamForm.idleOf(s.id, 'unknown'), s.idle, reason: '知らない変身でも落ちない');
    }
  });

  group('表示', () {
    late LivelyPetController control;
    setUp(() => control = LivelyPetController());

    Future<void> show(
      WidgetTester t,
      PetGrowth pet, {
      PetAssetCatalog? catalog,
      PetExpression expression = PetExpression.normal,
      bool sleeping = false,
      bool still = false,
      Widget? child,
    }) async {
      final c = catalog ?? _with({'fairy': _first});
      await t.pumpWidget(
        ProviderScope(
          overrides: [petAssetCatalogProvider.overrideWith((ref) => c)],
          child: MaterialApp(
            builder: (context, w) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: still),
              child: w!,
            ),
            home: Center(
              child:
                  child ??
                  LivelyPet(
                    pet: pet,
                    expression: expression,
                    sleeping: sleeping,
                    controller: control,
                  ),
            ),
          ),
        ),
      );
      await t.pump();
    }

    PetSprite sprite(WidgetTester t) =>
        t.widget<PetSprite>(find.byType(PetSprite));
    Future<void> end(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
    }

    testWidgets('変身・もとにもどる：反応は続き、ふとした表情は持ち越さない', (t) async {
      await show(t, _pet('normal'));
      control.showExpression(PetExpression.happy);
      await t.pump();
      await show(t, _pet('fairy'));
      expect(
        (sprite(t).form, sprite(t).expression),
        ('fairy', PetExpression.happy),
        reason: '？の木の実を食べてよろこんだ顔は、変身しても消えない',
      );
      await t.pump(const Duration(seconds: 3));
      expect(sprite(t).expression, isNot(PetExpression.happy));
      control.whim(PetExpression.troubled, const Duration(seconds: 6));
      await t.pump();
      expect(sprite(t).expression, PetExpression.troubled);
      // 期限が切れた
      await show(t, _pet('normal'));
      expect(
        (sprite(t).form, sprite(t).expression),
        ('normal', PetExpression.normal),
      );
      expect(control.whimFace, isNull);
      await t.pump(const Duration(seconds: 8));
      expect(sprite(t).form, 'normal');
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('眠ったまま、もとにもどっても、眠ったまま', (t) async {
      await show(t, _pet('fairy'), sleeping: true);
      expect(sprite(t).expression, PetExpression.sleep);
      await show(t, _pet('normal'), sleeping: true);
      expect(
        (sprite(t).form, sprite(t).expression),
        ('normal', PetExpression.sleep),
      );
      await end(t);
    });

    testWidgets('まばたき：正式の絵が届いたすがただけ', (t) async {
      for (final (form, blinks) in [('fairy', true), ('werewolf', false)]) {
        await show(t, _pet(form));
        var seen = false;
        for (var i = 0; i < 600; i++) {
          await t.pump(const Duration(milliseconds: 100));
          seen = seen || sprite(t).expression == PetExpression.blink;
        }
        expect(seen, blinks, reason: form);
        await end(t);
      }
    });

    testWidgets('どの反応・すがた・そろい具合でも落ちない。絵が読めなくても、場所は変わらない', (t) async {
      for (final c in [
        _with({}),
        _with({
          for (final f in DreamForm.all) f.id: [PetExpression.normal],
        }),
        _with({for (final f in DreamForm.all) f.id: _first}),
        _with({for (final f in DreamForm.all) f.id: _x}),
      ]) {
        for (final f in DreamForm.all) {
          await show(t, _pet(f.id), catalog: c, still: true);
          final rect = t.getRect(find.byType(PetSprite));
          for (final r in PatReaction.values) {
            control.react(r);
            await t.pump(const Duration(milliseconds: 50));
            await t.pump(const Duration(milliseconds: 50));
            expect(t.takeException(), isNull, reason: '${f.id} ${r.name}');
            expect(t.getRect(find.byType(PetSprite)), rect);
          }
          await end(t);
        }
      }
    });

    testWidgets('妖精は、ふわふわ浮く（もとの種族のように はずまない）', (t) async {
      Future<(double, double)> range(String form) async {
        await show(t, _pet(form));
        var low = 0.0, high = 0.0;
        for (var i = 0; i < 60; i++) {
          await t.pump(const Duration(milliseconds: 50));
          final y = t
              .widgetList<Transform>(
                find.descendant(
                  of: find.byType(LivelyPet),
                  matching: find.byType(Transform),
                ),
              )
              .fold(0.0, (s, w) => s + w.transform.getTranslation().y);
          if (y < low) low = y;
          if (y > high) high = y;
        }
        await end(t);
        return (low, high);
      }

      // はずむ動きは地面より下に行かない。浮く動きは、まんなかのまわりを上下する
      expect((await range('normal')).$2, 0);
      final (low, high) = await range('fairy');
      expect(low, lessThan(-12));
      expect(high, greaterThan(1));
    });

    testWidgets('起動した直後：一覧を読み終わるまで、絵文字の妖精を見せない', (t) async {
      final wait = Completer<PetAssetCatalog>();
      await t.pumpWidget(
        ProviderScope(
          overrides: [petAssetCatalogProvider.overrideWith((_) => wait.future)],
          child: const MaterialApp(
            home: PetSprite(
              speciesId: 'sanpodori',
              stage: GrowthStage.child,
              branch: null,
              form: 'fairy',
            ),
          ),
        ),
      );
      expect(find.byType(Text), findsNothing);
      wait.completeError(StateError('読めない'));
      await t.pump();
      await t.pump();
      expect(find.text('🧚'), findsOneWidget); // 読めないときは、いままでどおり絵文字
    });

    testWidgets('歩き・座り：合う顔の絵がない気持ちのときは、笑った顔で歩かず、立ち絵で気持ちを出す', (t) async {
      const poses = [
        PetExpression.walk,
        PetExpression.walk2,
        PetExpression.sit,
      ];
      // 小人は歩き・座りの顔もそろう。狼男は、ふつうの顔の歩き・座りだけ
      final c = _with({
        'werewolf': [..._first, ...poses],
        'dwarf': _x,
      });
      for (final (form, mood, walk, sit) in [
        ('werewolf', PetExpression.normal, true, true),
        ('werewolf', PetExpression.smile, true, true),
        ('werewolf', PetExpression.sulky, false, false),
        ('werewolf', PetExpression.sleepy, false, false),
        ('dwarf', PetExpression.sulky, true, true),
      ]) {
        final a = HomeActor()..setPace(0.3, 3);
        await show(
          t,
          _pet(form),
          catalog: c,
          child: LivelyPet(pet: _pet(form), expression: mood, actor: a),
        );
        final seen = <PetExpression>{};
        void see(List<ActStep> steps) {
          a.run(steps);
          seen.clear();
        }

        Future<void> ticks(int n) async {
          for (var i = 0; i < n; i++) {
            a.tick(0.05);
            await t.pump(const Duration(milliseconds: 50));
            seen.add(sprite(t).expression);
          }
        }

        see([const WalkTo(0.9)]);
        await ticks(30);
        final why = '$form ${mood.name} $seen';
        expect(seen.any((x) => x.name.startsWith('walk')), walk, reason: why);
        if (mood == PetExpression.sulky) {
          expect(seen, isNot(contains(PetExpression.walk)), reason: why);
          expect(seen, isNot(contains(PetExpression.normal)), reason: why);
        }
        a.place(0);
        see([const Sit(5)]);
        await ticks(30);
        expect(
          seen.any((x) => x.name.startsWith('sit')),
          sit,
          reason: '$form ${mood.name} $seen',
        );
        if (!sit) {
          // 立ち絵のその気持ち。まばたきの一瞬は、目を閉じた絵（ねむいときは sleep）になる
          expect(
            seen.difference({mood, PetExpression.blink, PetExpression.sleep}),
            isEmpty,
            reason: '$form ${mood.name} $seen',
          );
          expect(seen, contains(mood));
        }
        expect(t.takeException(), isNull);
        await end(t);
      }
    });

    testWidgets('島のおくりものの反応も、変身のすがたで出る', (t) async {
      await show(
        t,
        _pet('fairy'),
        still: true,
        child: GiftReaction(pet: _pet('fairy'), taste: GiftTaste.love),
      );
      expect(sprite(t).form, 'fairy');
      await end(t);
    });
  });

  // 素材は Git に入れないので、手元にあるときだけ確かめる
  final manifest = File('assets/pets_final/manifest.json');
  test('取り込んだ正式素材：3 人とも、依頼した 14 枚がそろい、仮の絵は 1 枚も出ない', () {
    List<PetAssetEntry> read(File f) => [
      for (final e
          in (jsonDecode(f.readAsStringSync()) as Map)['images'] as List)
        PetAssetEntry.fromJson(e as Map<String, dynamic>),
    ];
    final c = PetAssetCatalog.merged(
      read(File(PetAssetCatalog.manifestPath)),
      read(manifest),
    );
    for (final f in DreamForm.all) {
      for (final x in [
        ..._first,
        PetExpression.walk,
        PetExpression.walk2,
        PetExpression.sit,
      ]) {
        final i = c.resolveForm(f.id, x);
        expect(i.path, 'assets/pets_final/${f.id}__${x.name}.webp');
        expect(File(i.path!).existsSync(), isTrue, reason: i.path);
      }
      for (final x in _x) {
        expect(c.resolveForm(f.id, x).prototype, isFalse, reason: '$x');
      }
    }
  }, skip: !manifest.existsSync() ? '正式素材がない' : false);
}
