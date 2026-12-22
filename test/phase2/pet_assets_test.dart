// Phase 2a：素材の一覧（manifest.json）と、表示する画像の決め方。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/domain/pets/species.dart';

void main() {
  late PetAssetCatalog c;

  setUpAll(() {
    final json = jsonDecode(File(PetAssetCatalog.manifestPath).readAsStringSync());
    c = PetAssetCatalog([
      for (final e in json['images'] as List)
        PetAssetEntry.fromJson(e as Map<String, dynamic>),
    ]);
  });

  test('一覧のファイルはすべてあり、名前の規則どおり・pubspec に載っている', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final e in c.entries) {
      expect(File(e.file).existsSync(), isTrue, reason: e.file);
      final dir = e.file.substring(0, e.file.lastIndexOf('/') + 1);
      expect(pubspec, contains('- $dir'), reason: dir);
      if (e.form == null) {
        expect(
          e.file.endsWith(
            PetAssetCatalog.fileName(
              e.species!,
              GrowthStage.values.byName(e.stage!),
              e.branch,
              PetExpression.values.byName(e.expression),
            ),
          ),
          isTrue,
          reason: e.file,
        );
      }
      expect(e.status, 'prototype', reason: '正式素材はまだない');
    }
  });

  test('11 種類すべてに少なくとも 1 枚', () {
    for (final s in SpeciesCatalog.all) {
      expect(c.entries.where((e) => e.species == s.id), isNotEmpty, reason: s.id);
    }
  });

  test('ちょうどの画像・表情だけ代わり', () {
    final g = c.resolve('sanpodori', GrowthStage.adult, 'genki', PetExpression.happy);
    expect(g.match, PetImageMatch.exact);
    final t = c.resolve('sanpodori', GrowthStage.adult, 'tabi', PetExpression.happy);
    expect(t.match, PetImageMatch.otherExpression);
    expect(t.path, contains('__adult__tabi__normal'));
  });

  test('代わりの画像は「準備中」。別の分岐の画像は使わない', () {
    // わかどり（こども）：たびどり・げんきどりではなく、ひよこ（前の段階）
    final child = c.resolve('sanpodori', GrowthStage.child, null, PetExpression.normal);
    expect(child.match, PetImageMatch.substitute);
    expect(child.path, contains('__baby__'));
    // ひかり：選んだ分岐のおとなの画像だけ
    for (final b in ['genki', 'tabi']) {
      final l = c.resolve('sanpodori', GrowthStage.light, b, PetExpression.normal);
      expect(l.isSubstitute, isFalse, reason: 'おとな＋光が正式な見た目（準備中ではない）');
      expect(l.aura, isTrue);
      expect(l.path, contains('__adult__${b}__'));
    }
    // あしぽのおとな（かけあしぽ）：こどもの画像で代用（ほかの分岐はない）
    final a = c.resolve('ashipo', GrowthStage.adult, 'kake', PetExpression.normal);
    expect(a.isSubstitute, isTrue);
    expect(a.path, contains('__child__base__'));
  });

  test('たまごは、画像がなければ図形で描く（ほかの段階の絵を使わない）', () {
    expect(
      c.resolve('ashipo', GrowthStage.egg, null, PetExpression.normal).match,
      PetImageMatch.none,
    );
    expect(
      c.resolve('sanpodori', GrowthStage.egg, null, PetExpression.normal).match,
      PetImageMatch.exact,
    );
  });

  // 正式素材がまだない間の決まり。正式素材が届いたあとは test/ver2_1/dream_form_test.dart
  test('一時変身（ゆめのすがた）の仮素材：どの表情でも、別の人物の絵に入れ替わらない', () {
    for (final f in DreamForm.all) {
      final normal = c.resolveForm(f.id, PetExpression.normal);
      expect(normal.match, PetImageMatch.exact);
      for (final x in PetExpression.values) {
        final img = c.resolveForm(f.id, x);
        // 例外は、ふつうの絵の目を閉じた「眠り」だけ（あくびも、この絵で出す）
        if ((x == PetExpression.sleep || x == PetExpression.yawn) &&
            c.has('sanpodori', GrowthStage.adult, null, PetExpression.sleep, form: f.id)) {
          expect(img.path, contains('${f.id}__sleep'));
        } else {
          expect(img.path, normal.path, reason: '${f.id} $x');
        }
        expect(
          c.has('sanpodori', GrowthStage.adult, null, x, form: f.id),
          img.match == PetImageMatch.exact,
          reason: '${f.id} $x',
        );
      }
    }
  });
}
