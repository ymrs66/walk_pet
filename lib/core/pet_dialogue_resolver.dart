import '../data/models/pet.dart';
import '../data/models/pet_emotion.dart';

/// セリフの文脈
enum DialogueContext {
  normal, // 通常時
  rewardAvailable, // 報酬受取可能
  onStreak, // 連続達成中
}

/// stage × emotion × context からひとこと文言を解決する
///
/// 将来: JSON化やランダム化が容易な構造
class PetDialogueResolver {
  /// stage × emotion → ひとこと文言リスト (既存)
  static const Map<PetStage, Map<PetEmotion, List<String>>> _dialogues = {
    PetStage.stage1: {
      PetEmotion.normal: [
        'ぽかぽかしてる…',
        'なにかが動いた…？',
        'あったかいね…',
      ],
      PetEmotion.happy: [
        'おいしかった！',
        'しあわせ…',
        'もっとほしいな♪',
      ],
      PetEmotion.hungry: [
        'おなかすいた…',
        'なにかたべたい…',
        'ぐぅ…',
      ],
    },
    PetStage.stage2: {
      PetEmotion.normal: [
        'おさんぽしたいな！',
        'きょうもげんき！',
        'ぴよぴよ♪',
      ],
      PetEmotion.happy: [
        'おいしかった！！',
        'ごきげん～♪',
        'もぐもぐ大満足！',
      ],
      PetEmotion.hungry: [
        'おなかぺこぺこ…',
        'ごはんまだかなぁ…',
        'ちからがでない…',
      ],
    },
    PetStage.stage3: {
      PetEmotion.normal: [
        'おさんぽってたのしいね！',
        'いっしょに歩こう！',
        'きょうもいい天気！',
      ],
      PetEmotion.happy: [
        'さいこう！！',
        'ありがとう！大好き！',
        'おなかいっぱい♪',
      ],
      PetEmotion.hungry: [
        'おなかすいたよ～',
        'なにかたべたいなぁ',
        'ちょっとつかれた…',
      ],
    },
  };

  /// context別の追加セリフ（stage共通）
  static const Map<DialogueContext, List<String>> _contextDialogues = {
    DialogueContext.rewardAvailable: [
      'おみやげがあるみたい！',
      '何かみつけたよ！受け取って！',
      'プレゼントがとどいてるよ♪',
    ],
    DialogueContext.onStreak: [
      'れんぞくおさんぽ、すごい！',
      'まいにちたのしいね！',
      'きょうもいっしょにあるけた♪',
    ],
  };

  // -------------------------------------------------------
  // 変身フォーム別セリフ
  // -------------------------------------------------------

  /// form × emotion → ひとこと文言リスト
  static const Map<PetForm, Map<PetEmotion, List<String>>> _formDialogues = {
    PetForm.fairy: {
      PetEmotion.normal: [
        'きょうの風、きらきらしてるね♫',
        'おさんぽの道に魔法をかけたよ',
        'お花が話しかけてきたよ♪',
      ],
      PetEmotion.happy: [
        'きらきらきら～！✨',
        'しあわせの魔法、とどけ！',
        'おなかいっぱい…きらきら♫',
      ],
      PetEmotion.hungry: [
        '魔法のちからが足りない…',
        'おなかすいたよぅ…',
        '何かたべたいなぁ…✨',
      ],
    },
    PetForm.werewolf: {
      PetEmotion.normal: [
        'たくさん歩いたな！えらいぞ！',
        '安心しろ、ぼくがついてるぞ',
        'いい天気だな！走るか？',
      ],
      PetEmotion.happy: [
        'うまいぞぉ！ガオー！',
        '力がみなぎってくる！',
        'ありがとう！大事に食べるぞ！',
      ],
      PetEmotion.hungry: [
        '腹が減ったぞ…ガルル…',
        '何か食べないと力が…',
        'おなかすいた…でもやさしいぞ',
      ],
    },
    PetForm.dwarf: {
      PetEmotion.normal: [
        'いやあ、今日の散歩には語ることが多いね！',
        'この道、なかなか味があるよ',
        '知ってるかい？この花はね…',
      ],
      PetEmotion.happy: [
        'これはいい！語らせてくれ！',
        'うまい！これは記録するぞ！',
        'おお、これは珍しい♫',
      ],
      PetEmotion.hungry: [
        '話の途中だが…おなかが…',
        '考えるにはエネルギーが要る…',
        'まずは腹ごしらえだね！',
      ],
    },
  };

  /// stage × emotion × context からひとこと文言を取得
  /// context がマッチした場合はそちらを優先表示
  static String resolve(
    PetStage stage,
    PetEmotion emotion, {
    DialogueContext context = DialogueContext.normal,
  }) {
    // context 専用セリフがあればそちらを優先
    if (context != DialogueContext.normal) {
      final contextList = _contextDialogues[context];
      if (contextList != null && contextList.isNotEmpty) {
        return contextList[
            DateTime.now().millisecondsSinceEpoch % contextList.length];
      }
    }

    // 通常セリフ
    final emotionMap = _dialogues[stage];
    if (emotionMap == null) return '…';

    final list = emotionMap[emotion] ?? emotionMap[PetEmotion.normal] ?? ['…'];
    return list[DateTime.now().millisecondsSinceEpoch % list.length];
  }

  /// 変身フォーム専用セリフ解決
  ///
  /// 変身中の場合、フォーム別のセリフを返す。
  /// context が normal 以外なら context セリフを優先。
  /// 未変身なら通常の resolve にフォールバック。
  static String resolveForForm(
    PetForm form,
    PetStage stage,
    PetEmotion emotion, {
    DialogueContext context = DialogueContext.normal,
  }) {
    // 未変身なら従来処理
    if (form == PetForm.normal) {
      return resolve(stage, emotion, context: context);
    }

    // context 専用セリフがあればそちらを優先
    if (context != DialogueContext.normal) {
      final contextList = _contextDialogues[context];
      if (contextList != null && contextList.isNotEmpty) {
        return contextList[
            DateTime.now().millisecondsSinceEpoch % contextList.length];
      }
    }

    // フォーム別セリフ
    final formMap = _formDialogues[form];
    if (formMap == null) {
      return resolve(stage, emotion, context: context);
    }

    final list = formMap[emotion] ?? formMap[PetEmotion.normal] ?? ['…'];
    return list[DateTime.now().millisecondsSinceEpoch % list.length];
  }
}
