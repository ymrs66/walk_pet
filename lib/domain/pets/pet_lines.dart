import 'dart:math';

import 'growth.dart';
import 'idle_talk.dart';
import 'mood.dart';

/// 吹き出しのことば（Phase 2a）。なかよし度・状況で変わる。文字は Flutter で出す（画像に入れない）。
class PetLines {
  static const _egg = ['……（ことこと）', '……（あったかい）', '……（なにか動いた？）'];

  /// なかよし度のハート 0〜5 ごと
  static const _byHearts = <List<String>>[
    ['……はじめまして？', 'きょうはどこへ行くの？', 'じーっ'],
    ['いっしょにあるこう', 'おさんぽ、たのしいね', 'きみのこと、すこしわかってきた'],
    ['きょうもあえてうれしい！', 'ねえねえ、あっちに行ってみたい', 'もっとあるこう！'],
    ['きみといると元気がでる！', 'つぎのおみやげ、なにかな', 'えへへ、なかよし'],
    ['ずっといっしょだよ', 'きみの足音、すぐわかるよ', 'だいすき！'],
    ['きみはいちばんのなかま！', 'どこまでもいっしょに行こう', 'しあわせ〜'],
  ];

  static const hungry = ['おなかすいたなあ……', 'なにか食べたいな', 'おなかが ぐう〜って なったよ'];
  static const grumpy = ['むむ……', 'なんだか ひまだなあ', 'ちょっとだけ かまってほしいな'];
  static const happy = ['おいしかった！', 'ごちそうさま！', 'しあわせの味！'];
  static const sleepy = ['むにゃ……', 'zzz……', 'おやすみ……'];
  static const drowsy = ['ふぁ……ねむく なってきた', 'ふわぁ……', 'ちょっと ねむいかも……'];
  static const waking = ['ふぁ〜……', '……まだ ぽわぽわ する'];
  static const crabby = [
    '……むぅ、ねむい',
    '……もうちょっと ねたかったな',
    '……まだ ねむいのに',
    '……ぼーっと してたい',
  ];
  static const stuffed = ['おなか ぱんぱん〜', 'いまは ごはん、いらないや'];

  /// すねているとき（責めない・短く）
  static const sulking = [
    '……ぷい',
    '……いまは、そっとしてて',
    '……ふーんだ',
    '……（ちらっ）',
    '……もうすこし したら、ゆるす',
    '……おそと、みてる',
    '……べつに、おこって ないもん',
  ];

  /// 機嫌ごとのひとこと（ふつう・ごきげんなどは null。なかよし度のことばを使う）
  static List<String>? forMood(PetMood m) => switch (m) {
    PetMood.asleep => sleepy,
    PetMood.waking => waking,
    PetMood.crabby => crabby,
    PetMood.sleepy => drowsy,
    PetMood.stuffed => stuffed,
    PetMood.hungry => hungry,
    PetMood.grumpy => grumpy,
    PetMood.sulking => sulking,
    _ => null,
  };

  static const touched = ['くすぐったい！', 'えへへ', 'もっとなでて〜'];
  static const touchedLimit = ['きょうはたくさんなでてもらったよ', 'ふふ、ありがと'];
  static const branch = ['なんだかからだが熱い……！', 'すがたが変わりそう！'];
  static const souvenir = ['おみやげが届いてるよ！', 'みてみて、なにか見つけた！'];

  static String pick(List<String> list, [Random? r]) =>
      list[(r ?? Random()).nextInt(list.length)];

  static String forPet(
    PetGrowth pet, {
    PetMood mood = PetMood.normal,
    required bool branchPending,
    required bool hasSouvenir,
    Random? random,
  }) {
    if (pet.stage == GrowthStage.egg) {
      return pick(pet.nearGrowth ? IdleLines.nearHatch : _egg, random);
    }
    if (mood == PetMood.asleep) return pick(sleepy, random);
    if (branchPending) return pick(branch, random);
    if (hasSouvenir) return pick(souvenir, random);
    return pick(
      forMood(mood) ??
          (pet.nearGrowth ? IdleLines.nearGrowth : _byHearts[pet.hearts]),
      random,
    );
  }
}
