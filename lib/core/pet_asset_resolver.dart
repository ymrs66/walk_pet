import '../../data/models/pet.dart';
import '../../data/models/pet_emotion.dart';

/// stage × emotion から画像アセットパスを解決する
///
/// 命名規則:
///   通常: assets/images/pet/{stage}_{emotion}.webp
///   変身: assets/images/pet/forms/{form}_{emotion}.webp
/// フォールバック: emotion画像なし → normal → 絵文字
class PetAssetResolver {
  /// アセットベースパス
  static const String _basePath = 'assets/images/pet';

  /// 変身フォーム用ベースパス
  static const String _formsPath = 'assets/images/pet/forms';

  // --- 通常ペット (既存) ---

  /// stage × emotion → アセットパス
  /// 画像ファイルが存在しない可能性があるため、呼び出し側でエラーハンドリングすること
  static String assetPath(PetStage stage, PetEmotion emotion) {
    return '$_basePath/${_stageName(stage)}_${emotion.name}.webp';
  }

  /// フォールバック用: normal のアセットパス
  static String normalAssetPath(PetStage stage) {
    return '$_basePath/${_stageName(stage)}_normal.webp';
  }

  /// Stage名 (ファイル名用)
  static String _stageName(PetStage stage) {
    switch (stage) {
      case PetStage.stage1:
        return 'stage1';
      case PetStage.stage2:
        return 'stage2';
      case PetStage.stage3:
        return 'stage3';
    }
  }

  // --- 変身フォーム ---

  /// form × emotion → アセットパス
  static String formAssetPath(PetForm form, PetEmotion emotion) {
    return '$_formsPath/${_formName(form)}_${emotion.name}.webp';
  }

  /// フォールバック用: form の normal アセットパス
  static String formNormalAssetPath(PetForm form) {
    return '$_formsPath/${_formName(form)}_normal.webp';
  }

  /// Form名 (ファイル名用)
  static String _formName(PetForm form) {
    switch (form) {
      case PetForm.normal:
        return 'normal'; // 通常はこのパスを使わない
      case PetForm.fairy:
        return 'fairy';
      case PetForm.werewolf:
        return 'werewolf';
      case PetForm.dwarf:
        return 'dwarf';
    }
  }

  /// 全ステージ × 全感情のアセットパスリスト (pubspec.yaml 参考用)
  static List<String> allAssetPaths() {
    final paths = <String>[];
    for (final stage in PetStage.values) {
      for (final emotion in PetEmotion.values) {
        paths.add(assetPath(stage, emotion));
      }
    }
    return paths;
  }
}
