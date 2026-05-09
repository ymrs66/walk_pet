import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/models/pet.dart';

void main() {
  group('Pet Model', () {
    test('旧形式のJSONからfromJsonしても落ちないこと（後方互換性）', () {
      final oldJson = {
        'id': 'test_1',
        'name': 'ポチ',
        'exp': 5,
        'stage': PetStage.stage2.index,
        // form, formUntilDate が存在しない
      };

      final pet = Pet.fromJson(oldJson);

      expect(pet.id, 'test_1');
      expect(pet.name, 'ポチ');
      expect(pet.exp, 5);
      expect(pet.stage, PetStage.stage2);
      expect(pet.form, PetForm.normal, reason: '旧形式ではformがnormalになること');
      expect(pet.formUntilDate, isNull);
      expect(pet.isTransformed, isFalse);
    });

    test('copyWithで変身状態を変更できること', () {
      const initialPet = Pet(
        id: 'test_1',
        name: 'ポチ',
        exp: 10,
        stage: PetStage.stage2,
      );

      final transformedPet = initialPet.copyWith(form: PetForm.fairy);

      expect(transformedPet.form, PetForm.fairy);
      expect(transformedPet.isTransformed, isTrue);
      expect(transformedPet.formLabel, 'かわいい妖精');
      expect(transformedPet.formEmoji, '🧚');
      expect(transformedPet.exp, 10, reason: '他のプロパティは維持されること');
      expect(transformedPet.stage, PetStage.stage2);
    });

    test('exp変更時のstage判定は従来通り機能すること', () {
      const pet = Pet(
        id: 'test_1',
        name: 'ポチ',
        exp: 0,
        form: PetForm.werewolf,
      );

      final leveledUpPet = pet.copyWith(exp: 15);

      expect(leveledUpPet.exp, 15);
      expect(leveledUpPet.stage, PetStage.stage3, reason: 'exp15なのでstage3になること');
      expect(leveledUpPet.form, PetForm.werewolf, reason: 'formは維持されること');
    });
    
    test('formに不正なindexが入っているJSONでもクラッシュしないこと', () {
      final invalidJson = {
        'id': 'test_1',
        'name': 'ポチ',
        'exp': 5,
        'stage': PetStage.stage2.index,
        'form': 999, // 不正なインデックス
      };

      final pet = Pet.fromJson(invalidJson);
      expect(pet.form, PetForm.normal);
    });
  });
}
