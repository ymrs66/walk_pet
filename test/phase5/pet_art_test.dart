// Phase 5：正式素材の取り込みと、表情・ひかり・食事の表示（報告書 113）
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/presentation/widgets/pet2/light_aura.dart';
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';
import 'package:walk_pet/presentation/widgets/pet2/pet_sprite.dart';

PetAssetEntry _e(String key, {String status = 'prototype', String dir = 'p'}) {
  final [species, stage, branch, x] = key.split('/');
  return PetAssetEntry.fromJson({
    'species': species,
    'stage': stage,
    'branch': branch,
    'expression': x,
    'file': '$dir/${species}__${stage}__${branch}__$x.webp',
    'status': status,
  });
}

PetAssetEntry _f(String key) => _e(key, status: 'final', dir: 'f');

PetGrowth _pet(
  String id, {
  GrowthStage stage = GrowthStage.child,
  String? branch,
}) => PetGrowth(
  id: id,
  speciesId: 'ashipo',
  name: id,
  stage: stage,
  branch: branch,
  energy: 0,
  affinity: 0,
  stageSeen: stage,
  isPartner: true,
  form: 'normal',
  createdAt: '2026-12-01',
);

class _Bundle extends CachingAssetBundle {
  _Bundle(this.files);
  final Map<String, String> files;
  @override
  Future<ByteData> load(String key) async {
    final s = files[key];
    if (s == null) throw FlutterError('ない：$key');
    return ByteData.sublistView(utf8.encode(s));
  }
}

void main() {
  const child = GrowthStage.child, adult = GrowthStage.adult;
  const light = GrowthStage.light;

  group('正式素材と仮素材', () {
    test('normal が届いたすがただけ、丸ごと正式に替わる（仮と正式を混ぜない）', () {
      final c = PetAssetCatalog.merged(
        [
          _e('ashipo/child/base/normal'),
          _e('ashipo/child/base/happy'),
          _e('ashipo/baby/base/normal'),
          _e('ashipo/baby/base/sleep'),
        ],
        [
          _f('ashipo/child/base/normal'),
          _f('ashipo/child/base/sleep'),
          _f('ashipo/baby/base/sleep'),
        ],
      );
      PetImage at(GrowthStage s, PetExpression x) =>
          c.resolve('ashipo', s, null, x);
      expect(at(child, PetExpression.sleep).path, startsWith('f/'));
      // よろこびは仮しかない → 正式の normal（仮の絵にもどらない）
      final happy = at(child, PetExpression.happy);
      expect(happy.path, 'f/ashipo__child__base__normal.webp');
      expect(happy.prototype, isFalse);
      expect(happy.match, PetImageMatch.otherExpression);
      // normal がまだのすがたは、仮のまま
      expect(at(GrowthStage.baby, PetExpression.sleep).path, startsWith('p/'));
      expect(c.waiting, hasLength(1));
    });

    test('正式の一覧がない・壊れていても、仮素材だけで動く', () async {
      final base = jsonEncode({
        'images': [
          {
            'species': 'ashipo',
            'stage': 'child',
            'branch': 'base',
            'expression': 'normal',
            'file': 'p/a.webp',
            'status': 'prototype',
          },
        ],
      });
      for (final broken in [null, '', '{"images":[{}]}', '[]']) {
        final c = await PetAssetCatalog.load(
          _Bundle({
            PetAssetCatalog.manifestPath: base,
            '${PetAssetCatalog.finalDir}manifest.json': ?broken,
          }),
        );
        expect(c.entries, hasLength(1), reason: '$broken');
      }
    });

    test('置き場所は pubspec にあり、中身は Git に入らない', () {
      expect(
        File('pubspec.yaml').readAsStringSync(),
        contains('- ${PetAssetCatalog.finalDir}\n'),
      );
      final ignore = File('.gitignore').readAsLinesSync();
      expect(ignore, contains('${PetAssetCatalog.finalDir}*'));
      final r = Process.runSync('git', ['ls-files', PetAssetCatalog.finalDir]);
      if (r.exitCode == 0) {
        expect(
          '${r.stdout}'.split('\n').where((f) => f.trim().isNotEmpty),
          everyElement(endsWith('.gitkeep')),
        );
      }
    });
  });

  group('ひかり', () {
    test('専用の画像が優先。なければ同じ分岐のおとな（表情もそのまま）＋光', () {
      final adultOnly = PetAssetCatalog([
        _e('ashipo/adult/kake/normal'),
        _e('ashipo/adult/kake/happy'),
        _e('ashipo/adult/kake/eat'),
        _e('ashipo/adult/nonbiri/normal'),
        _e('ashipo/adult/nonbiri/sleep'),
        // ひかりの normal がないので、まだ使わない
        _e('ashipo/light/kake/sleep'),
      ]);
      PetImage kake(PetExpression x) =>
          adultOnly.resolve('ashipo', light, 'kake', x);
      for (final x in [PetExpression.normal, PetExpression.eat]) {
        expect(kake(x).path, 'p/ashipo__adult__kake__${x.name}.webp');
        expect(kake(x).match, PetImageMatch.exact);
        expect(kake(x).aura, isTrue);
      }
      expect(kake(PetExpression.delighted).path, contains('kake__happy'));
      // ねむりは のんびりあしぽ にしかない → 別の分岐は使わず、かけあしぽの normal
      expect(kake(PetExpression.sleep).path, contains('adult__kake__normal'));
      expect(adultOnly.has('ashipo', light, 'kake', PetExpression.eat), isTrue);
      expect(
        adultOnly.has('ashipo', light, 'kake', PetExpression.sleep),
        isFalse,
      );

      final own = PetAssetCatalog([
        ...adultOnly.entries,
        _e('ashipo/light/kake/normal'),
      ]);
      final i = own.resolve('ashipo', light, 'kake', PetExpression.eat);
      expect(i.path, contains('light__kake__normal'));
      expect(i.aura, isFalse);
      expect(
        own.resolve('ashipo', light, 'kake', PetExpression.sleep).path,
        contains('light__kake__sleep'),
      );
    });

    test('おとなの画像がその分岐になければ、別の分岐・種族ではなく前の段階（準備中）', () {
      final c = PetAssetCatalog([
        _e('ashipo/adult/nonbiri/normal'),
        _e('sanpodori/adult/kake/normal'),
        _e('ashipo/child/base/normal'),
      ]);
      final i = c.resolve('ashipo', light, 'kake', PetExpression.normal);
      expect(i.path, contains('ashipo__child__base'));
      expect(i.isSubstitute, isTrue);
      expect(i.aura, isTrue);
    });
  });

  group('表示', () {
    late LivelyPetController control;

    Future<void> show(
      WidgetTester t,
      PetGrowth pet,
      List<PetExpression> have, {
      bool sleeping = false,
      bool reduce = false,
    }) async {
      final c = PetAssetCatalog([
        for (final x in have) ...[
          _e('ashipo/child/base/${x.name}'),
          _e('ashipo/adult/kake/${x.name}'),
        ],
      ]);
      await t.pumpWidget(
        ProviderScope(
          overrides: [petAssetCatalogProvider.overrideWith((ref) => c)],
          child: MaterialApp(
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduce),
                child: Center(
                  child: LivelyPet(
                    pet: pet,
                    expression: PetExpression.normal,
                    sleeping: sleeping,
                    controller: control,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
    }

    PetExpression face(WidgetTester t) =>
        t.widget<PetSprite>(find.byType(PetSprite)).expression;
    Future<void> end(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
    }

    const all = PetExpression.values;
    setUp(() => control = LivelyPetController());

    testWidgets('ごはん：食べる顔 → よろこぶ顔 → ふつう。寝ていても同じ', (t) async {
      for (final sleeping in [false, true]) {
        await show(t, _pet('a'), all, sleeping: sleeping);
        control.eat(control.celebrate);
        await t.pump();
        expect(face(t), PetExpression.eat);
        await t.pump(const Duration(milliseconds: 1500));
        expect(face(t), PetExpression.happy);
        await t.pump(const Duration(milliseconds: 2400));
        expect(face(t), sleeping ? PetExpression.sleep : PetExpression.normal);
        await end(t);
      }
    });

    testWidgets('食べる絵がなければ、すぐよろこぶ（いままでどおり）', (t) async {
      await show(t, _pet('a'), const [PetExpression.normal]);
      control.eat(control.celebrate);
      await t.pump();
      expect(face(t), PetExpression.happy);
      await end(t);
    });

    testWidgets('食べている途中でなでる・ごほうびをもらうと、新しい反応だけが残る', (t) async {
      await show(t, _pet('a'), all);
      var after = 0;
      control.eat(() => after++);
      await t.pump(const Duration(milliseconds: 300));
      control.react(PatReaction.shy);
      await t.pump(const Duration(milliseconds: 1500));
      expect(face(t), PetExpression.shy);
      expect(after, 0);
      // 困り顔のあいだのごほうびは、困り顔にかくれない
      control.showExpression(PetExpression.troubled);
      control.cheer();
      await t.pump();
      expect(face(t), PetExpression.happy);
      control.react(PatReaction.delighted);
      await t.pump();
      expect(face(t), PetExpression.delighted);
      await end(t);
    });

    testWidgets('パートナーを替えたら、前の顔・動き・食後の反応を持ち越さない', (t) async {
      await show(t, _pet('a'), all);
      var after = 0;
      control.eat(() => after++);
      await t.pump(const Duration(milliseconds: 300));
      await show(t, _pet('b'), all);
      expect(face(t), PetExpression.normal);
      await t.pump(const Duration(seconds: 2));
      expect(after, 0);
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('どの表情でも、絵の位置・大きさは同じ。画像が読めなくても落ちない', (t) async {
      await show(t, _pet('a'), all, reduce: true);
      final rect = t.getRect(find.byType(PetSprite));
      for (final x in all) {
        control.showExpression(x);
        await t.pump();
        await t.pump();
        expect(face(t), x);
        expect(t.getRect(find.byType(PetSprite)), rect, reason: x.name);
        expect(t.takeException(), isNull);
      }
      await end(t);
    });

    testWidgets('ひかり：おとなの絵に光。準備中の印なし。動きを減らす設定では止まる', (t) async {
      for (final reduce in [false, true]) {
        await show(
          t,
          _pet('a', stage: light, branch: 'kake'),
          all,
          reduce: reduce,
        );
        expect(find.byType(LightAura), findsOneWidget);
        expect(find.byType(PreparingBadge), findsNothing);
        if (reduce) {
          await t.pump(const Duration(seconds: 1));
          expect(t.hasRunningAnimations, isFalse);
        }
        await end(t);
      }
      await show(t, _pet('a', stage: adult, branch: 'kake'), all);
      expect(find.byType(LightAura), findsNothing);
      await end(t);
    });
  });
}
