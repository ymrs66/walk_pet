import '../../data/models/food.dart';
import '../../data/models/pet.dart';

/// 食材ごとの絵文字
String foodEmoji(String foodId) {
  switch (foodId) {
    case 'kinomi':
      return '🫐';
    case 'ninjin':
      return '🥕';
    case 'osakana':
      return '🐟';
    case 'mystery_berry':
      return '❓';
    default:
      return '🍽️';
  }
}

/// 餌やり時のリアクション文言
///
/// 差し替え・追加しやすいよう Map で管理。
/// 将来はランダム選択やペット種別で分岐も可能。
const Map<String, String> feedingReactions = {
  'kinomi': 'しゃくしゃく食べた！',
  'ninjin': 'うれしそうに食べた！',
  'osakana': '大好物みたい！',
  'mystery_berry': 'ふしぎな光に包まれた…！',
};

/// 食材IDからリアクション文言を取得
String getFeedingReaction(String foodId) {
  return feedingReactions[foodId] ?? 'もぐもぐ食べた！';
}

// -------------------------------------------------------
// 変身フォーム別リアクション
// -------------------------------------------------------

/// form × foodId → 専用リアクション
const Map<PetForm, Map<String, String>> _formFeedingReactions = {
  PetForm.fairy: {
    'kinomi': 'きらきら嬉しそう！',
    'ninjin': '魔法の粉がふわっと舞った！',
    'osakana': 'お魚に魔法をかけて食べた♪',
  },
  PetForm.werewolf: {
    'kinomi': 'がぶっと食べた！ワイルド！',
    'ninjin': 'にんじんも力に変える！',
    'osakana': '力が湧いてきたみたい！でも優しいまま！',
  },
  PetForm.dwarf: {
    'kinomi': 'きのみの歴史を語り始めた！',
    'ninjin': 'にんじんについて語り始めた！',
    'osakana': 'おさかなの調理法を3つ教えてくれた！',
  },
};

/// 変身フォーム用リアクション取得
///
/// form × foodId の専用リアクションがあればそちらを、
/// なければ通常の feedingReaction にフォールバック。
String getTransformFeedingReaction(PetForm form, String foodId) {
  if (form == PetForm.normal) return getFeedingReaction(foodId);
  final formMap = _formFeedingReactions[form];
  if (formMap != null && formMap.containsKey(foodId)) {
    return formMap[foodId]!;
  }
  return getFeedingReaction(foodId);
}

/// 報酬の残り歩数メッセージ
String stepsRemainingMessage(Food food, int currentSteps) {
  final remaining = food.requiredSteps - currentSteps;
  if (remaining <= 0) return '達成！';
  return 'あと $remaining歩';
}

/// 食材の説明文を取得 (世界観)
String foodDescription(String foodId) {
  final food = findFoodById(foodId);
  return food?.description ?? '';
}

