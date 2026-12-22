// Ver.2.1：すねた子のまばたきの途中で、ふつうの顔（開いた笑顔のまばたき）が一瞬出ない（報告書 177）。
//
// 前は scene_test「眺めつづけても：すねている」が、まれに失敗していた。まばたき（140 ミリ秒）の
// 途中で「ふとした怒り顔」が始まると、怒り顔のまばたきの絵がないため、残りの間だけ
// ふつうの顔のまばたきが出ていた
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';
import 'package:walk_pet/presentation/widgets/pet2/pet_sprite.dart';

final _catalog = PetAssetCatalog([
  for (final x in [
    PetExpression.normal,
    PetExpression.blink,
    PetExpression.sulky,
    PetExpression.sulkyblink,
    PetExpression.angry,
    PetExpression.troubled,
  ])
    PetAssetEntry(
      file: 'test/${x.name}.webp',
      expression: x.name,
      status: 'final',
      species: 'sanpodori',
      stage: 'child',
      branch: 'base',
    ),
]);

void main() {
  for (final whim in [
    PetExpression.angry,
    PetExpression.troubled,
    PetExpression.sulky,
  ]) {
    testWidgets('まばたきの途中で顔が変わっても、ふつうの顔をはさまない：${whim.name}', (t) async {
      final control = LivelyPetController();
      await t.pumpWidget(
        ProviderScope(
          overrides: [petAssetCatalogProvider.overrideWith((ref) => _catalog)],
          child: MaterialApp(
            home: LivelyPet(
              pet: const PetGrowth(
                id: 'a',
                speciesId: 'sanpodori',
                name: 'a',
                energy: 7000,
                stage: GrowthStage.child,
                stageSeen: GrowthStage.child,
                affinity: 0,
                isPartner: true,
                branch: null,
                form: 'normal',
                createdAt: '2026-12-01',
              ),
              expression: PetExpression.sulky,
              controller: control,
            ),
          ),
        ),
      );
      await t.pump();
      PetExpression face() =>
          t.widget<PetSprite>(find.byType(PetSprite)).expression;
      var blinks = 0;
      for (var i = 0; i < 12000 && blinks < 5; i++) {
        await t.pump(const Duration(milliseconds: 20));
        if (face() != PetExpression.sulkyblink) continue;
        blinks++;
        control.whim(whim, const Duration(seconds: 1));
        for (var k = 0; k < 10; k++) {
          await t.pump(const Duration(milliseconds: 20));
          expect(face(), isNot(PetExpression.blink));
          expect(face(), isNot(PetExpression.normal));
        }
        await t.pump(const Duration(seconds: 1));
      }
      expect(blinks, 5, reason: 'まばたきを 5 回見た');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }
}
