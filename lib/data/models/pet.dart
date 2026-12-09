import '../../core/clock.dart';

/// ペットの変身形態
enum PetForm {
  normal,
  fairy,
  werewolf,
  dwarf,
}

/// ペットの成長段階
enum PetStage {
  stage1, // EXP 0-4
  stage2, // EXP 5-11
  stage3, // EXP 12+
}

/// ペットモデル
class Pet {
  final String id;
  final String name;
  final int exp;
  final PetStage stage;
  final PetForm form;
  final String? formUntilDate;

  const Pet({
    required this.id,
    required this.name,
    this.exp = 0,
    this.stage = PetStage.stage1,
    this.form = PetForm.normal,
    this.formUntilDate,
  });

  /// EXPからStageを自動判定して新しいPetを生成
  Pet copyWith({
    String? id,
    String? name,
    int? exp,
    PetForm? form,
    String? formUntilDate,
  }) {
    final newExp = exp ?? this.exp;
    return Pet(
      id: id ?? this.id,
      name: name ?? this.name,
      exp: newExp,
      stage: stageFromExp(newExp),
      form: form ?? this.form,
      formUntilDate: formUntilDate ?? this.formUntilDate,
    );
  }

  /// 名前だけを変えた Pet（EXP・段階・姿・変身期限はそのまま。段階を EXP から再計算しない）
  Pet renamed(String newName) {
    return Pet(
      id: id,
      name: newName,
      exp: exp,
      stage: stage,
      form: form,
      formUntilDate: formUntilDate,
    );
  }

  /// 変身を解除して通常姿に戻す
  Pet clearForm() {
    return Pet(
      id: id,
      name: name,
      exp: exp,
      stage: stage,
      form: PetForm.normal,
      formUntilDate: null,
    );
  }

  /// 変身の残り日数（おおまか）。未変身 or 期限なしなら null。
  int? get remainingFormDays {
    if (form == PetForm.normal || formUntilDate == null) return null;
    try {
      final until = DateTime.parse(formUntilDate!);
      final diff = until.difference(AppClock.now()).inDays;
      return diff < 0 ? 0 : diff;
    } catch (_) {
      return null;
    }
  }

  /// EXP値からStageを判定
  static PetStage stageFromExp(int exp) {
    if (exp >= 12) return PetStage.stage3;
    if (exp >= 5) return PetStage.stage2;
    return PetStage.stage1;
  }

  /// Stage表示用の絵文字
  String get stageEmoji {
    switch (stage) {
      case PetStage.stage1:
        return '🥚';
      case PetStage.stage2:
        return '🐣';
      case PetStage.stage3:
        return '🐓';
    }
  }

  /// Stage表示用のラベル
  String get stageLabel {
    switch (stage) {
      case PetStage.stage1:
        return 'たまご';
      case PetStage.stage2:
        return 'ひよこ';
      case PetStage.stage3:
        return 'げんきどり';
    }
  }

  bool get isTransformed => form != PetForm.normal;

  /// 変身期限切れかどうか
  bool get isFormExpired {
    if (form == PetForm.normal) return false;
    if (formUntilDate == null) return true;
    try {
      return AppClock.now().isAfter(DateTime.parse(formUntilDate!));
    } catch (_) {
      return true;
    }
  }

  String get formLabel {
    switch (form) {
      case PetForm.normal:
        return stageLabel;
      case PetForm.fairy:
        return 'かわいい妖精';
      case PetForm.werewolf:
        return '優しい狼男';
      case PetForm.dwarf:
        return 'おしゃべりな小人';
    }
  }

  String get formEmoji {
    switch (form) {
      case PetForm.normal:
        return stageEmoji;
      case PetForm.fairy:
        return '🧚';
      case PetForm.werewolf:
        return '🐺';
      case PetForm.dwarf:
        return '🧝';
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'exp': exp,
        'stage': stage.index,
        'form': form.index,
        'formUntilDate': formUntilDate,
      };

  factory Pet.fromJson(Map<String, dynamic> json) {
    final formIndex = json['form'] as int?;
    final form = (formIndex != null && formIndex >= 0 && formIndex < PetForm.values.length)
        ? PetForm.values[formIndex]
        : PetForm.normal;

    return Pet(
      id: json['id'] as String,
      name: json['name'] as String,
      exp: json['exp'] as int,
      stage: PetStage.values[json['stage'] as int],
      form: form,
      formUntilDate: json['formUntilDate'] as String?,
    );
  }

  /// デフォルトのペット
  static const Pet defaultPet = Pet(
    id: 'pet_001',
    name: 'ぴよすけ',
  );
}
