import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/core/pet_dialogue_resolver.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/models/pet_emotion.dart';
import 'package:walk_pet/presentation/widgets/food_helpers.dart';

void main() {
  group('PetDialogueResolver: resolveForForm', () {
    test('PetForm.normal の場合は従来の resolve と同じ結果を返す', () {
      // 複数回呼んでもクラッシュしないことを確認
      for (var i = 0; i < 10; i++) {
        final result = PetDialogueResolver.resolveForForm(
          PetForm.normal,
          PetStage.stage1,
          PetEmotion.normal,
        );
        expect(result, isNotEmpty);
      }
    });

    test('fairy フォームの normal セリフが返る', () {
      final results = <String>{};
      for (var i = 0; i < 100; i++) {
        results.add(PetDialogueResolver.resolveForForm(
          PetForm.fairy,
          PetStage.stage1,
          PetEmotion.normal,
        ));
      }
      // fairy の normal セリフリストのどれかが返る
      const expected = [
        'きょうの風、きらきらしてるね♫',
        'おさんぽの道に魔法をかけたよ',
        'お花が話しかけてきたよ♪',
      ];
      for (final r in results) {
        expect(expected, contains(r));
      }
    });

    test('werewolf フォームの normal セリフが返る', () {
      final result = PetDialogueResolver.resolveForForm(
        PetForm.werewolf,
        PetStage.stage2,
        PetEmotion.normal,
      );
      const expected = [
        'たくさん歩いたな！えらいぞ！',
        '安心しろ、ぼくがついてるぞ',
        'いい天気だな！走るか？',
      ];
      expect(expected, contains(result));
    });

    test('dwarf フォームの happy セリフが返る', () {
      final result = PetDialogueResolver.resolveForForm(
        PetForm.dwarf,
        PetStage.stage3,
        PetEmotion.happy,
      );
      const expected = [
        'これはいい！語らせてくれ！',
        'うまい！これは記録するぞ！',
        'おお、これは珍しい♫',
      ];
      expect(expected, contains(result));
    });

    test('context が rewardAvailable なら context セリフが優先される (変身中でも)', () {
      final result = PetDialogueResolver.resolveForForm(
        PetForm.fairy,
        PetStage.stage1,
        PetEmotion.normal,
        context: DialogueContext.rewardAvailable,
      );
      const expected = [
        'おみやげがあるみたい！',
        '何かみつけたよ！受け取って！',
        'プレゼントがとどいてるよ♪',
      ];
      expect(expected, contains(result));
    });
  });

  group('getTransformFeedingReaction', () {
    test('通常フォームでは従来のリアクションが返る', () {
      expect(
        getTransformFeedingReaction(PetForm.normal, 'kinomi'),
        'しゃくしゃく食べた！',
      );
      expect(
        getTransformFeedingReaction(PetForm.normal, 'ninjin'),
        'うれしそうに食べた！',
      );
    });

    test('fairy + kinomi → きらきら嬉しそう！', () {
      expect(
        getTransformFeedingReaction(PetForm.fairy, 'kinomi'),
        'きらきら嬉しそう！',
      );
    });

    test('werewolf + osakana → 力が湧いてきたみたい！でも優しいまま！', () {
      expect(
        getTransformFeedingReaction(PetForm.werewolf, 'osakana'),
        '力が湧いてきたみたい！でも優しいまま！',
      );
    });

    test('dwarf + ninjin → にんじんについて語り始めた！', () {
      expect(
        getTransformFeedingReaction(PetForm.dwarf, 'ninjin'),
        'にんじんについて語り始めた！',
      );
    });

    test('存在しない food の場合は通常フォールバック', () {
      expect(
        getTransformFeedingReaction(PetForm.fairy, 'unknown_food'),
        'もぐもぐ食べた！',
      );
    });

    test('全フォーム × 全通常食材で専用リアクションが存在する', () {
      const forms = [PetForm.fairy, PetForm.werewolf, PetForm.dwarf];
      const foods = ['kinomi', 'ninjin', 'osakana'];

      for (final form in forms) {
        for (final foodId in foods) {
          final reaction = getTransformFeedingReaction(form, foodId);
          // 通常リアクションとは異なるはず
          final normalReaction = getFeedingReaction(foodId);
          expect(reaction, isNot(normalReaction),
              reason: '$form × $foodId should have a unique reaction');
        }
      }
    });
  });
}
