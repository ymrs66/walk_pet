import 'dart:math';

import 'growth.dart';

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

  static const hungry = ['おなかすいたなあ……', 'なにか食べたいな', 'ぐう……'];
  static const grumpy = ['むむ……', 'なんだか ひまだなあ', 'ちょっとだけ かまってほしいな'];
  static const happy = ['おいしかった！', 'ごちそうさま！', 'しあわせの味！'];
  static const sleepy = ['むにゃ……', 'zzz……', 'おやすみ……'];
  static const touched = ['くすぐったい！', 'えへへ', 'もっとなでて〜'];
  static const touchedLimit = ['きょうはたくさんなでてもらったよ', 'ふふ、ありがと'];
  static const branch = ['なんだかからだが熱い……！', 'すがたが変わりそう！'];
  static const souvenir = ['おみやげが届いてるよ！', 'みてみて、なにか見つけた！'];

  static String pick(List<String> list, [Random? r]) =>
      list[(r ?? Random()).nextInt(list.length)];

  static String forPet(
    PetGrowth pet, {
    required bool hungry,
    required bool sleeping,
    required bool branchPending,
    required bool hasSouvenir,
    bool grumpy = false,
    Random? random,
  }) {
    if (pet.stage == GrowthStage.egg) return pick(_egg, random);
    if (sleeping) return pick(sleepy, random);
    if (branchPending) return pick(branch, random);
    if (hasSouvenir) return pick(souvenir, random);
    if (hungry) return pick(PetLines.hungry, random);
    if (grumpy) return pick(PetLines.grumpy, random);
    return pick(_byHearts[pet.hearts], random);
  }
}
