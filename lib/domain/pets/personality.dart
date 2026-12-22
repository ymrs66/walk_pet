import 'package:flutter/foundation.dart';

import 'egg_care.dart';
import 'growth.dart';
import 'pet_assets.dart';

/// キャラクターの性格（Phase 4e・暫定）。
///
/// 性格ごとの違いは、すべてこのファイルのマスターデータ（[PersonalityProfile]）で決める。
/// 画面は [PatRules.react] の結果（反応・表情・セリフ・なかよし度の増減）を表示するだけにして、
/// 性格による条件分岐を各画面に書かない。
enum Personality {
  friendly('人懐っこい', 'だれとでもすぐ仲良くなる。なでられるのが大好き', 'たくさん なでても平気。ごはんも おくりものも よろこぶよ'),
  clingy('甘えん坊', 'いつもそばにいたい。仲良くなるほど、もっと甘える', 'なでるほど よろこぶよ。会いにくると、とってもうれしそう'),
  easygoing(
    'マイペース',
    'のんびり屋。自分のペースを大事にしている',
    'なでるのは 3 回くらいまでが ちょうどいい。続けすぎると おこっちゃうので、少し時間をあけてね',
  ),
  shy('恥ずかしがり屋', '照れ屋さん。でも本当は、かまってほしい', 'はじめは照れるけれど、なかよくなると すなおに よろこぶよ'),
  wary(
    '警戒心が強い',
    '用心深い。慣れるまで時間がかかる',
    '出会ったばかりは、なでても なかよし度が増えないよ。まずは ごはんや おくりもので 仲良くなろう',
  ),
  cool('クール', 'そっけないけれど、ちゃんと見ている', 'しつこく なでるのは にがて。ほどほどに かまってあげよう'),
  fickle('きまぐれ', 'その日の気分で、反応がころころ変わる', 'きげんは なでるたびに変わるよ。いやがったら 少し時間をあけてね');

  const Personality(this.label, this.description, this.hint);
  final String label;

  /// プロフィールの性格の説明（Phase 4h）
  final String description;

  /// ふれあい方のヒント（Phase 4h）
  final String hint;
}

/// なかよしの段階（ハートの数から決める）
enum Closeness {
  /// 出会ったばかり（ハート 0）
  stranger('出会ったばかり'),

  /// 少し慣れた（ハート 1〜2）
  warming('少し慣れた'),

  /// 仲良し（ハート 3〜4）
  friend('仲良し'),

  /// とても仲良し（ハート 5）
  bestFriend('とても仲良し');

  const Closeness(this.label);
  final String label;

  static Closeness of(int affinity) => switch (Affinity.hearts(affinity)) {
    0 => stranger,
    1 || 2 => warming,
    3 || 4 => friend,
    _ => bestFriend,
  };
}

/// なでたときの反応
enum PatReaction {
  /// 警戒する・そっけない
  wary,

  /// いつもどおり
  calm,

  /// 照れ・戸惑いながら受け入れる
  shy,

  /// 喜ぶ
  happy,

  /// 甘える・大喜び
  delighted,

  /// 軽く嫌がる（困る手前。Phase 4f）
  reluctant,

  /// 困る（なですぎ）
  troubled,

  /// 怒る（嫌がっているのにさらに続けた）
  angry,

  // ---- 寝ているとき（Phase 4o。セリフは `WakeStyle`） ----

  /// なでても、まだ寝ている
  asleep,

  /// 目をさました
  drowsy,

  /// 起こされて不機嫌
  crabby;

  /// 寝ている・寝起きの反応（なかよし度は変わらない）
  bool get resting => this == asleep || this == drowsy || this == crabby;

  /// 表情（素材の表情 ID）
  PetExpression get expression => switch (this) {
    wary || calm => PetExpression.normal,
    shy => PetExpression.shy,
    happy => PetExpression.happy,
    delighted => PetExpression.delighted,
    // 戸惑い・困り：どちらも困り顔（強さは、記号と体の動きで分ける）
    reluctant || troubled => PetExpression.troubled,
    angry => PetExpression.angry,
    asleep => PetExpression.sleep,
    drowsy => PetExpression.sleepy,
    crabby => PetExpression.troubled,
  };

  /// 嫌がっている（なかよし度は増えない）
  bool get negative => this == reluctant || this == troubled || this == angry;

  /// 気持ちを表す記号（画像がない表情を補う。ホーム・島で共通）
  String get symbol => switch (this) {
    wary => '…',
    calm => '♪',
    shy => '♡ ///',
    happy || delighted => '♥',
    reluctant => '💧',
    troubled => '💦',
    angry => '💢',
    asleep => '💤',
    drowsy => '🥱',
    crabby => '💢',
  };
}

/// 性格 1 つ分のマスターデータ
@immutable
class PersonalityProfile {
  const PersonalityProfile({
    required this.base,
    required this.tolerance,
    this.reluctantSteps = 0,
    this.angerMargin,
    this.canSulk = false,
    this.gainFrom = Closeness.stranger,
    this.lines = const {},
  });

  /// なかよしの段階ごとの、ふつうになでたときの反応（[Closeness] の順に 4 つ）
  final List<PatReaction> base;

  /// 続けてなでても平気な回数（[Closeness] の順に 4 つ）。超えると困る。
  /// 1 日の加算（3 回）をじゃましないよう、どれも [PatRules.minTolerance] 以上
  final List<int> tolerance;

  /// 平気な回数を超えてから、困る前に「軽く嫌がる」回数（0 なら すぐ困る）
  final int reluctantSteps;

  /// 平気な回数を超えてから、さらに何回なでると怒るか（null は怒らない）。
  /// [reluctantSteps] を含めて数える
  final int? angerMargin;

  /// この段階より前は、なでてもなかよし度が増えない（警戒心が強い子。ごはん・おくりものでは増える）
  final Closeness gainFrom;

  /// 怒ったとき、なかよし度が少し下がることがある（1 日 1 回・−1・0 未満にはならない）
  final bool canSulk;

  /// この性格だけのセリフ（なければ [PatLines.common]）
  final Map<PatReaction, List<String>> lines;
}

/// 性格のマスターデータ（値は暫定。調整はここだけ）
class Personalities {
  static const profiles = <Personality, PersonalityProfile>{
    Personality.friendly: PersonalityProfile(
      base: [
        PatReaction.happy,
        PatReaction.happy,
        PatReaction.delighted,
        PatReaction.delighted,
      ],
      tolerance: [4, 5, 7, 10],
      lines: {
        PatReaction.happy: ['えへへ、うれしい！', 'もっとあそぼ！', 'なでなで、だいすき！'],
        PatReaction.troubled: ['ちょ、ちょっとまって〜', 'くすぐったすぎるよ〜'],
      },
    ),
    Personality.clingy: PersonalityProfile(
      base: [
        PatReaction.shy,
        PatReaction.happy,
        PatReaction.delighted,
        PatReaction.delighted,
      ],
      tolerance: [5, 8, 12, 20],
      lines: {
        PatReaction.happy: ['もっと、もっと〜', 'ずっと なでてて〜'],
        PatReaction.delighted: ['だいすき！ はなれないで〜', 'すりすり……しあわせ〜'],
        PatReaction.troubled: ['ちょっとだけ、きゅうけい……', 'あとで また なでてね'],
      },
    ),
    // マイペース（あるきのこ）：1〜3 回は平気・4 回目で軽く嫌がる・5〜6 回目で困る・7 回目で怒って −1
    Personality.easygoing: PersonalityProfile(
      base: [
        PatReaction.calm,
        PatReaction.calm,
        PatReaction.happy,
        PatReaction.happy,
      ],
      tolerance: [3, 3, 3, 3],
      reluctantSteps: 1,
      angerMargin: 3,
      canSulk: true,
      lines: {
        PatReaction.calm: ['……ん〜？', 'のんびり〜', 'ふわぁ……'],
        PatReaction.happy: ['……きもちいい〜', 'ぽかぽか〜'],
        PatReaction.reluctant: ['……ん〜、もう いいかな〜', 'ちょっと、まったり したいな〜'],
        PatReaction.troubled: ['いまは、ぼーっとしたいの……', 'ちょっと、ひとりの じかん〜'],
        PatReaction.angry: ['もう〜！ ほうしが でちゃう！', 'むぅ〜、しつこいの きらい〜'],
      },
    ),
    Personality.shy: PersonalityProfile(
      base: [
        PatReaction.shy,
        PatReaction.shy,
        PatReaction.happy,
        PatReaction.delighted,
      ],
      tolerance: [3, 4, 6, 9],
      lines: {
        PatReaction.shy: ['あ、あの……', 'て、てれるよぅ……', '……（もじもじ）'],
        PatReaction.troubled: ['は、はずかしい……！', 'み、みないで〜'],
      },
    ),
    Personality.wary: PersonalityProfile(
      base: [
        PatReaction.wary,
        PatReaction.shy,
        PatReaction.happy,
        PatReaction.delighted,
      ],
      tolerance: [3, 3, 4, 6],
      angerMargin: 2,
      canSulk: true,
      // 出会ったばかりは、なでても なかよし度が増えない（ごはん・おくりものから仲良くなる）
      gainFrom: Closeness.warming,
      lines: {
        PatReaction.wary: ['……だれ？（まだ なでられるのは にがてみたい）', '……（じっと みている）', '……ちかい'],
        PatReaction.shy: ['……すこしだけなら', '……べつに、いやじゃない'],
        PatReaction.troubled: ['……もう いい', '……やめて'],
        PatReaction.angry: ['もう！ しらない！', 'しつこい！'],
      },
    ),
    Personality.cool: PersonalityProfile(
      base: [
        PatReaction.wary,
        PatReaction.calm,
        PatReaction.calm,
        PatReaction.happy,
      ],
      tolerance: [3, 4, 5, 7],
      angerMargin: 3,
      canSulk: true,
      lines: {
        PatReaction.wary: ['……ふん', '……なに？'],
        PatReaction.calm: ['……まあ、わるくない', '……すきにすれば'],
        PatReaction.happy: ['……ありがと', '……きみなら、いいよ'],
        PatReaction.troubled: ['……そのくらいで', '……しつこいのは、きらい'],
        PatReaction.angry: ['いいかげんにして', 'もう おしまい！'],
      },
    ),
    Personality.fickle: PersonalityProfile(
      base: [
        PatReaction.calm,
        PatReaction.happy,
        PatReaction.happy,
        PatReaction.delighted,
      ],
      tolerance: [3, 5, 6, 8],
      angerMargin: 3,
      canSulk: true,
      lines: {
        PatReaction.calm: ['きょうは そういう きぶんじゃ……あ、やっぱりいいよ', 'ふーん'],
        PatReaction.happy: ['いまは なでて いいよ！', 'きぶん いいかも！'],
        PatReaction.troubled: ['あきちゃった〜', 'もう べつの きぶん〜'],
        PatReaction.angry: ['ぷいっ！', 'もう しらない〜！'],
      },
    ),
  };

  /// 種族ごとの性格。初期 3 種族は指示どおり。残りの 8 種族は紹介文（企画 10・32）に合わせた
  /// 暫定の値（Phase 4i）
  static const bySpecies = <String, Personality>{
    'sanpodori': Personality.friendly,
    'ashipo': Personality.clingy,
    'arukinoko': Personality.easygoing,
    'pokke': Personality.friendly, // 人なつっこい・世話好き
    'koromichi': Personality.shy, // 照れ屋で無口
    'mofuashi': Personality.clingy, // 甘えん坊
    'yomichiboshi': Personality.cool, // 静か・物知り
    'chizurin': Personality.cool, // きちょうめん・地図に夢中
    'fairy': Personality.fickle, // いたずら好き
    'werewolf': Personality.wary, // 怖がりで用心深い
    'dwarf': Personality.friendly, // おしゃべり
  };

  /// 書いていない種族は「人懐っこい」
  static Personality of(String speciesId) =>
      bySpecies[speciesId] ?? Personality.friendly;

  static PersonalityProfile profile(Personality p) => profiles[p]!;
}

/// どの性格にもあるセリフ
class PatLines {
  static const common = <PatReaction, List<String>>{
    PatReaction.wary: ['……', '……（すこし はなれた）'],
    PatReaction.calm: ['ん？', 'なあに？'],
    PatReaction.shy: ['え、えへへ……', 'てれるなぁ'],
    PatReaction.happy: ['くすぐったい！', 'えへへ', 'もっとなでて〜'],
    PatReaction.delighted: ['だいすき！', 'しあわせ〜！'],
    PatReaction.reluctant: ['……ん、もう いいかな', 'ちょっとだけ、まって'],
    PatReaction.troubled: ['ちょっと つかれちゃった……', 'すこし やすませて〜'],
    PatReaction.angry: ['もう！', 'ぷんぷん！'],
    PatReaction.asleep: ['すぅ……すぅ……'],
    PatReaction.drowsy: ['ふぁ〜……'],
    PatReaction.crabby: ['……まだ ねむいよ'],
  };

  /// たまごのとき
  static const egg = ['……（ことこと ゆれた）', '……（あったかい）'];

  /// たまごを、きょうの回数より多くなでたとき（弱い順。Ver.2.1。[EggCare]）
  static const eggEnough = '……（もう じゅうぶん みたい）';
  static const eggRest = 'そろそろ そっとしてあげよう';
  static const eggTired = '……（ぷるぷる。すこし そっとしてほしいみたい）';

  /// 機嫌がなおったとき
  static const recovered = ['……もう、おこってないよ', 'きげん なおったよ'];

  /// なかよし度が下がったとき（表示用）
  static const sulked = 'すねちゃった……（なかよし度 −1）';

  static List<String> of(Personality p, PatReaction r) =>
      Personalities.profile(p).lines[r] ?? common[r]!;
}

/// なでた結果
@immutable
class PatOutcome {
  const PatOutcome({
    required this.reaction,
    required this.personality,
    required this.closeness,
    required this.streak,
    this.gained = false,
    this.sulked = false,
    this.recovered = false,
    this.line = '',
    this.growth = 0,
    this.evolved = false,
  });

  final PatReaction reaction;
  final Personality personality;
  final Closeness closeness;

  /// 続けてなでた回数（今回を含む）
  final int streak;

  /// なかよし度 +1（1 日 3 回まで）
  final bool gained;

  /// なかよし度 −1（1 日 1 回まで）
  final bool sulked;

  /// しばらく時間をあけたので、困っていた・怒っていた機嫌がなおった
  final bool recovered;
  final String line;

  /// 入った育成エネルギー（たまごのときだけ。Ver.2.1）
  final int growth;

  /// なでて、かえった
  final bool evolved;

  PatOutcome grown(int growth, {required bool evolved}) => PatOutcome(
    reaction: reaction,
    personality: personality,
    closeness: closeness,
    streak: streak,
    gained: gained,
    sulked: sulked,
    recovered: recovered,
    line: line,
    growth: growth,
    evolved: evolved,
  );

  PetExpression get expression => reaction.expression;
}

/// なでたときの決まり（純粋な関数。保存は data 層）
class PatRules {
  /// この時間なでなければ、続けてなでた回数が 0 にもどる（機嫌がなおる）
  static const calmAfter = Duration(seconds: 60);

  /// どの性格も、続けて 3 回までは困らない（1 日 3 回の加算を守る）
  static const minTolerance = 3;

  /// 1 日に下がるなかよし度の上限（1 匹ごと）
  static const dailySulkLimit = 1;

  /// 前になでたときから [calmAfter] 以上あいていたら、続けて数えない
  static int nextStreak(int streak, DateTime? lastAt, DateTime now) {
    if (lastAt == null || now.difference(lastAt) >= calmAfter) return 1;
    return streak + 1;
  }

  /// 困る・怒るまでの回数
  static int tolerance(Personality p, Closeness c) {
    final t = Personalities.profile(p).tolerance[c.index];
    return t < minTolerance ? minTolerance : t;
  }

  /// その回の反応を決める。
  ///
  /// - [streak]：今回を含めた、続けてなでた回数
  /// - [prevStreak]・[lastAt]：前の状態（機嫌がなおったかの表示用）
  /// - [touchesToday]：きょう、なかよし度が増えた回数
  /// - [sulkedToday]：きょう、もう下がったか
  /// - [seed]：セリフを選ぶ（同じ状態なら同じセリフ）
  static PatOutcome react({
    required Personality personality,
    required int affinity,
    required int streak,
    required int touchesToday,
    required bool sulkedToday,
    int prevStreak = 0,
    bool wasReset = false,
    int dailyLimit = 3,
    int seed = 0,
    bool egg = false,
  }) {
    final profile = Personalities.profile(personality);
    final closeness = Closeness.of(affinity);
    if (egg) {
      // たまご：まだ性格は出さない。きょうの回数を使い切ったあと、続けてなでたときだけ
      // 反応が変わる（Ver.2.1。[EggCare]）
      final gained = touchesToday < dailyLimit;
      final tired = !gained && streak >= EggCare.tiredFrom;
      final rest = !gained && streak >= EggCare.restFrom;
      return PatOutcome(
        reaction: tired
            ? PatReaction.troubled
            : rest
            ? PatReaction.wary
            : PatReaction.calm,
        personality: personality,
        closeness: closeness,
        streak: streak,
        gained: gained,
        sulked: tired && !sulkedToday && affinity > 0,
        line: gained
            ? PatLines.egg[seed % PatLines.egg.length]
            : tired
            ? PatLines.eggTired
            : rest
            ? PatLines.eggRest
            : PatLines.eggEnough,
      );
    }
    final tol = tolerance(personality, closeness);
    final margin = profile.angerMargin;
    final PatReaction reaction;
    if (margin != null && streak > tol + margin) {
      reaction = PatReaction.angry;
    } else if (streak > tol + profile.reluctantSteps) {
      reaction = PatReaction.troubled;
    } else if (streak > tol) {
      reaction = PatReaction.reluctant;
    } else if (personality == Personality.fickle && streak.isEven) {
      // きまぐれ：なでるたびに、きぶんがころころ変わる
      reaction = profile.base[closeness.index] == PatReaction.calm
          ? PatReaction.happy
          : PatReaction.calm;
    } else {
      reaction = profile.base[closeness.index];
    }
    final gained =
        !reaction.negative &&
        touchesToday < dailyLimit &&
        closeness.index >= profile.gainFrom.index;
    final sulked =
        reaction == PatReaction.angry &&
        profile.canSulk &&
        !sulkedToday &&
        affinity > 0;
    // 困っていた・怒っていたあと、時間をあけてなでたら機嫌がなおる
    final recovered =
        wasReset && !reaction.negative && prevStreak > tol && streak == 1;
    final lines = PatLines.of(personality, reaction);
    var line = recovered
        ? PatLines.recovered[seed % PatLines.recovered.length]
        : lines[seed % lines.length];
    if (sulked) line = '$line\n${PatLines.sulked}';
    return PatOutcome(
      reaction: reaction,
      personality: personality,
      closeness: closeness,
      streak: streak,
      gained: gained,
      sulked: sulked,
      recovered: recovered,
      line: line,
    );
  }
}
