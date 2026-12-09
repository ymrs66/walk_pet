import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/core/pet_asset_resolver.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/models/pet_emotion.dart';

void main() {
  group('PetAssetResolver: 通常ペット (既存)', () {
    test('stage × emotion でパスが生成される', () {
      expect(
        PetAssetResolver.assetPath(PetStage.stage1, PetEmotion.normal),
        'assets/images/pet/stage1_normal.webp',
      );
      expect(
        PetAssetResolver.assetPath(PetStage.stage2, PetEmotion.happy),
        'assets/images/pet/stage2_happy.webp',
      );
      expect(
        PetAssetResolver.assetPath(PetStage.stage3, PetEmotion.hungry),
        'assets/images/pet/stage3_hungry.webp',
      );
    });

    test('normalAssetPath は _normal.webp を返す', () {
      expect(
        PetAssetResolver.normalAssetPath(PetStage.stage1),
        'assets/images/pet/stage1_normal.webp',
      );
    });
  });

  group('PetAssetResolver: 変身フォーム', () {
    test('form × emotion でパスが生成される', () {
      expect(
        PetAssetResolver.formAssetPath(PetForm.fairy, PetEmotion.normal),
        'assets/images/pet/forms/fairy_normal.webp',
      );
      expect(
        PetAssetResolver.formAssetPath(PetForm.werewolf, PetEmotion.happy),
        'assets/images/pet/forms/werewolf_happy.webp',
      );
      expect(
        PetAssetResolver.formAssetPath(PetForm.dwarf, PetEmotion.hungry),
        'assets/images/pet/forms/dwarf_hungry.webp',
      );
    });

    test('formNormalAssetPath は _normal.webp を返す', () {
      expect(
        PetAssetResolver.formNormalAssetPath(PetForm.fairy),
        'assets/images/pet/forms/fairy_normal.webp',
      );
      expect(
        PetAssetResolver.formNormalAssetPath(PetForm.werewolf),
        'assets/images/pet/forms/werewolf_normal.webp',
      );
      expect(
        PetAssetResolver.formNormalAssetPath(PetForm.dwarf),
        'assets/images/pet/forms/dwarf_normal.webp',
      );
    });
  });

  group('Pet: 変身時の表示プロパティ', () {
    test('PetForm.normal の場合は既存 stageEmoji が返る', () {
      const pet = Pet(
        id: 'test',
        name: 'テスト',
        stage: PetStage.stage2,
        form: PetForm.normal,
      );
      expect(pet.isTransformed, isFalse);
      expect(pet.formEmoji, pet.stageEmoji);
      expect(pet.formLabel, pet.stageLabel);
    });

    test('PetForm.fairy の場合は fairy 用の絵文字・ラベルが返る', () {
      const pet = Pet(
        id: 'test',
        name: 'テスト',
        form: PetForm.fairy,
      );
      expect(pet.isTransformed, isTrue);
      expect(pet.formEmoji, '🧚');
      expect(pet.formLabel, 'かわいい妖精');
    });

    test('PetForm.werewolf の場合は werewolf 用の絵文字・ラベルが返る', () {
      const pet = Pet(
        id: 'test',
        name: 'テスト',
        form: PetForm.werewolf,
      );
      expect(pet.isTransformed, isTrue);
      expect(pet.formEmoji, '🐺');
      expect(pet.formLabel, '優しい狼男');
    });

    test('PetForm.dwarf の場合は dwarf 用の絵文字・ラベルが返る', () {
      const pet = Pet(
        id: 'test',
        name: 'テスト',
        form: PetForm.dwarf,
      );
      expect(pet.isTransformed, isTrue);
      expect(pet.formEmoji, '🧝');
      expect(pet.formLabel, 'おしゃべりな小人');
    });
  });

  group('PetDisplay: フォールバックチェーン', () {
    test('happy 画像がない場合は normal パスへフォールバックする設計', () {
      // formAssetPath(fairy, happy) != formNormalAssetPath(fairy)
      // → fallbackPath が設定される
      final emotionPath =
          PetAssetResolver.formAssetPath(PetForm.fairy, PetEmotion.happy);
      final normalPath =
          PetAssetResolver.formNormalAssetPath(PetForm.fairy);

      expect(emotionPath, isNot(normalPath));
      expect(emotionPath, 'assets/images/pet/forms/fairy_happy.webp');
      expect(normalPath, 'assets/images/pet/forms/fairy_normal.webp');
    });

    test('emotion=normal の場合は fallbackPath が null になる設計', () {
      final emotionPath =
          PetAssetResolver.formAssetPath(PetForm.fairy, PetEmotion.normal);
      final normalPath =
          PetAssetResolver.formNormalAssetPath(PetForm.fairy);

      // 同じパスなので fallbackPath は不要
      expect(emotionPath, normalPath);
    });
  });
}
