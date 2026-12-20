import 'dart:math';

import 'package:flutter/foundation.dart';

import 'mood.dart';
import 'personality.dart';
import 'pet_lines.dart';
import 'scene.dart';

/// ペットの自発的なふるまい（Phase 4g・暫定）。
///
/// ホームでしばらく何もしていないとき、ペットがひとりごと・あくび・おひるね・見わたす・
/// ハートや音符・小さなジャンプをする。何をするか・何を言うかは、すべてこのファイルで決める
/// （純粋な関数。タイマー・画面は presentation 側）。
///
/// - 使うのは**いまあるデータだけ**：性格・なかよし度・時間帯・島の住人・受け取った探索の結果。
///   いない住人・まだ受け取っていない素材の話はしない（呼ぶ側が [IdleContext] に入れない）。
/// - まだ見つけていないエリア・種族の名前は出さない（好奇心のセリフは名前を言わない）。
/// - ペナルティ（おなかがすいて弱る・放置で減る）は一切ない。見た目とセリフだけ。
enum IdleTopic {
  /// ひとりごと（なかよし度で変わる）
  musing,

  /// 時間帯のひとこと
  time,

  /// あくび
  yawn,

  /// おひるね（ひる・ゆうがただけ。数秒で起きる）
  nap,

  /// まわりを見わたす
  lookAround,

  /// ハート（少し慣れてから）
  hearts,

  /// 音符（はなうた）
  notes,

  /// 小さなジャンプ
  hop,

  /// だいすきな食材の話
  food,

  /// ほかの住人の話
  resident,

  /// 最近の探索・見つけた素材の話
  finds,

  /// まだ行っていない場所への好奇心（場所の名前は言わない）
  curiosity,

  /// もうすぐの楽しみ（新しい場所・成長・一緒に食べたい物。Phase 6-3e）
  upcoming,

  /// 久しぶりに開いたときのおでむかえ
  greet,

  /// ねているときのねごと
  sleepTalk,
}

/// 見た目の動き（ペットの絵の動き。presentation の LivelyPet が描く）
enum IdleMotion { none, yawn, nap, lookAround, hearts, notes, hop, cheer }

/// 時間帯（presentation の DayPhase と同じ並び）
enum IdleTime { morning, day, evening, night }

/// 住人（島に住んでいる、ほかのペット）
@immutable
class IdleResident {
  const IdleResident({required this.name, this.egg = false});
  final String name;
  final bool egg;
}

/// 受け取った探索の結果（まだ受け取っていないものは入れない）
@immutable
class IdleFind {
  const IdleFind({
    required this.materialName,
    required this.areaName,
    required this.finderName,
    this.byMe = false,
  });
  final String materialName;
  final String areaName;
  final String finderName;

  /// このペット自身が見つけた
  final bool byMe;
}

/// その場の状況（呼ぶ側が、いまのデータから作る）
@immutable
class IdleContext {
  const IdleContext({
    required this.personality,
    required this.closeness,
    required this.time,
    this.speciesId,
    this.egg = false,
    this.sleeping = false,
    this.hungry = false,
    this.drowsy = false,
    this.favoriteFood,
    this.residents = const [],
    this.finds = const [],
    this.hasUnexplored = false,
    this.nearArea = false,
    this.nearGrowth = false,
    this.snack,
    this.bestPartner = false,
    this.away,
    this.mood = PetMood.normal,
  });

  /// いまの機嫌（Phase 6-7）。話題・動き・ひとりごとを、機嫌に合う物だけにする
  final PetMood mood;

  final Personality personality;
  final Closeness closeness;
  final IdleTime time;

  /// 種族だけのセリフ（[IdleLines.bySpecies]）に使う。なければ性格のセリフだけ
  final String? speciesId;
  final bool egg;
  final bool sleeping;

  /// おなかぺこぺこ（Phase 4m）。ひとりごとに少しまざるだけ（責めない・急かさない）
  final bool hungry;

  /// 眠そう（Phase 4o）。あくび・おひるねがふえる
  final bool drowsy;

  /// だいすきな食材の名前（決まっていない種族は null）
  final String? favoriteFood;

  /// ほかの住人（このペットは入れない）
  final List<IdleResident> residents;

  /// 受け取った探索の結果（新しい順）
  final List<IdleFind> finds;

  /// まだ開いていないエリアがある
  final bool hasUnexplored;

  /// もうすぐ新しいエリアが開く・もうすぐ成長する
  final bool nearArea;
  final bool nearGrowth;

  /// 持っている、島のたべものの名前（なければ null）
  final String? snack;

  /// 大の仲良し以上（Phase 6-3c）
  final bool bestPartner;

  /// 前にホームを見てからの時間（おでむかえ用。わからなければ null）
  final Duration? away;
}

/// 1 回分のふるまい
@immutable
class IdleBeat {
  const IdleBeat(this.topic, this.motion, this.line);
  final IdleTopic topic;
  final IdleMotion motion;
  final String line;

  @override
  String toString() => 'IdleBeat($topic, $motion, $line)';
}

/// 性格ごとのセリフ（書いていない話題は [IdleLines.common]）
@immutable
class IdleVoice {
  const IdleVoice({this.lines = const {}, this.favored = const {}});

  /// 話題 → セリフ。`{food}`・`{name}`・`{mat}`・`{area}`・`{who}` は呼ぶときに埋める
  final Map<IdleTopic, List<String>> lines;

  /// この性格がよくする話題（重みを 2 倍）
  final Set<IdleTopic> favored;
}

/// 間隔などの決まり（値は暫定。調整はここだけ）
class IdleRules {
  /// 自発的なふるまいの間隔（暫定：20〜60 秒。報告書127 で 30〜90 秒から変更）
  static const minGap = Duration(seconds: 20);
  static const maxGap = Duration(seconds: 60);

  /// なでる・ごはんなど、ユーザーの操作のあとはこの間なにもしない（操作への反応を優先）
  static const quietAfterUser = Duration(seconds: 12);

  /// これだけ操作がないと眠くなる（Phase 4o）
  static const drowsyAfter = Duration(minutes: 3);
  static const drowsyTimes = 5;

  /// 止めていた理由（ダイアログ・進化など）があったときの、つぎの確かめまで
  static const retry = Duration(seconds: 8);

  /// これ以上あいていたら、おでむかえする
  static const greetAfter = Duration(hours: 8);

  /// これ以上あいていたら「ひさしぶり」
  static const longAway = Duration(days: 3);

  /// 同じセリフをくり返さないために覚えておく回数（だまっていた回も数える）。7 分ほど
  static const memory = 10;

  /// ことばの少ない状態（眠っている・たまごなど）でも、この回数は同じセリフを言わない。
  /// 言えることばがなければ、動きだけにする
  static const sameAgain = 5;

  /// つぎまでの間隔（[min]〜[max] のあいだでばらつかせる）
  static Duration nextGap(
    Random r, {
    Duration min = minGap,
    Duration max = maxGap,
  }) {
    final span = max.inMilliseconds - min.inMilliseconds;
    return min + Duration(milliseconds: span <= 0 ? 0 : r.nextInt(span + 1));
  }

  /// おでむかえするか
  static bool shouldGreet(Duration? away) => away != null && away >= greetAfter;
}

/// セリフのマスターデータ（暫定）
class IdleLines {
  /// どの性格にもあるセリフ
  static const common = <IdleTopic, List<String>>{
    IdleTopic.musing: ['……ふんふん', 'きょうは なにしよう', 'ここ、いごこち いいな'],
    IdleTopic.yawn: ['ふわぁ〜……', 'ちょっと ねむいかも……'],
    IdleTopic.nap: ['すぅ……すぅ……', '……むにゃ（おひるね中）'],
    IdleTopic.lookAround: ['……？ なにか きこえた？', 'きょろきょろ……'],
    IdleTopic.hearts: ['えへへ……', 'いっしょだと たのしいね'],
    IdleTopic.notes: ['ふんふふ〜ん♪', 'るんるん♪'],
    IdleTopic.hop: ['ぴょん！', 'からだ うごかしたい！'],
    IdleTopic.food: ['{food}、たべたいな〜', '{food}のこと かんがえてた'],
    IdleTopic.resident: ['{name}、げんきかな', '{name}と あそびたいな'],
    IdleTopic.finds: ['{area}で {mat}、みつかったね', '{mat}、きれいだったね'],
    IdleTopic.curiosity: ['島のむこうには、なにが あるのかな', 'まだ しらない ばしょ、いってみたいな'],
    IdleTopic.greet: ['おかえり！ まってたよ', 'あ、きてくれた！'],
    IdleTopic.sleepTalk: ['むにゃ……', '……zzz', '……えへへ（ねごと）'],
  };

  /// たまごのとき（性格はまだ出さない）
  static const egg = ['……（ことこと）', '……（ぴくっ）', '……（あったかい）', '……（なにか きこえる？）'];

  /// しばらく会っていなかったとき（[IdleRules.longAway] 以上）
  static const longAway = <String>['ひさしぶり！ あいたかったよ', 'また あえて うれしいな'];

  /// 時間帯のひとこと
  static const time = <IdleTime, List<String>>{
    IdleTime.morning: ['おはよう！ きょうも よろしくね', 'あさの くうき、きもちいいね'],
    IdleTime.day: ['いい てんき〜', 'おさんぽ びより だね'],
    IdleTime.evening: ['ゆうやけ、きれいだね', 'そらが オレンジいろ……'],
    IdleTime.night: ['よるは しずかだね……', 'ほし、みえるかな'],
  };

  /// なかよしになる前のひとりごと（出会ったばかり・少し慣れた）
  static const musingShy = ['……じーっ', '……ここ、どこだろう'];

  /// 性格ごとのセリフ
  static const voices = <Personality, IdleVoice>{
    Personality.friendly: IdleVoice(
      favored: {IdleTopic.hop, IdleTopic.notes, IdleTopic.resident},
      lines: {
        IdleTopic.musing: ['ねえねえ、あそぼ！', 'きょうは どこまで いく？', 'わくわく するね！'],
        IdleTopic.food: ['{food}、だいすき！ また たべたいな', '{food}の ゆめ みちゃいそう'],
        IdleTopic.resident: ['{name}も いっしょに あそべたらいいのに！', '{name}に あいたいな〜'],
        IdleTopic.finds: ['{mat}、みつけた ときの こと おぼえてる？', '{area}、また いきたいね！'],
        IdleTopic.greet: ['おかえり〜！ まってたよ！', 'わーい！ きてくれた！'],
        IdleTopic.curiosity: ['あっちの ほう、なにが あるのかな！', 'まだ いってない ばしょ、いってみたい！'],
      },
    ),
    Personality.clingy: IdleVoice(
      favored: {IdleTopic.hearts, IdleTopic.greet},
      lines: {
        IdleTopic.musing: ['ねえ、そばに いてね', 'ずっと いっしょが いいな', 'かまって〜'],
        IdleTopic.hearts: ['すき すき〜', 'えへへ、ここに いてくれて うれしい'],
        IdleTopic.food: ['{food}、いっしょに たべたいな', '{food}……あーんして ほしいな'],
        IdleTopic.resident: ['{name}も いいけど、きみが いちばん', '{name}と なかよく できるかな'],
        IdleTopic.greet: ['あいたかったよ〜！', 'おかえり！ ぎゅーって して〜'],
      },
    ),
    // マイペース（あるきのこ）：あくび・おひるねが多い
    Personality.easygoing: IdleVoice(
      favored: {IdleTopic.yawn, IdleTopic.nap, IdleTopic.musing},
      lines: {
        IdleTopic.musing: ['……のんびり〜', 'ぽかぽか〜', '……くも、ながれてる〜'],
        IdleTopic.yawn: ['ふわぁ〜……', '……ねむねむ〜'],
        IdleTopic.nap: ['……ちょっとだけ、おひるね〜', 'すぅ……すぅ……'],
        IdleTopic.food: ['{food}……あとで たべよ〜', '{food}、ゆっくり かじりたいな〜'],
        IdleTopic.resident: ['{name}、いまごろ なにしてるかな〜', '{name}と ひなたぼっこ したいな〜'],
        IdleTopic.finds: ['{area}の {mat}……しっとりしてたね〜', '……{mat}、またみつかるかな〜'],
        IdleTopic.greet: ['……あ、おかえり〜', 'ふわぁ……きてたの〜？'],
        IdleTopic.curiosity: ['……とおくの ほう、いつか いってみよ〜', '……まだ しらない ばしょ、あるんだって〜'],
      },
    ),
    Personality.shy: IdleVoice(
      favored: {IdleTopic.lookAround},
      lines: {
        IdleTopic.musing: ['……あの、えっと……', '……（ちらっ）', '……みてた？'],
        IdleTopic.hearts: ['……い、いっしょだと あんしん', '……えへへ'],
        IdleTopic.greet: ['あ……お、おかえり……', '……まってた、かも'],
      },
    ),
    Personality.wary: IdleVoice(
      favored: {IdleTopic.lookAround},
      lines: {
        IdleTopic.musing: ['……ふん', '……（あたりを うかがっている）'],
        IdleTopic.lookAround: ['……なにか いる？', '……きをつけて'],
        IdleTopic.hearts: ['……べつに、きらいじゃない', '……きみは、まあ いいよ'],
        IdleTopic.greet: ['……きたの', '……ん、おかえり'],
      },
    ),
    Personality.cool: IdleVoice(
      favored: {IdleTopic.musing, IdleTopic.time},
      lines: {
        IdleTopic.musing: ['……しずかで いい', '……かぜが きもちいい'],
        IdleTopic.hearts: ['……きみと いると、わるくない', '……ありがと'],
        IdleTopic.greet: ['……おかえり', '……まあ、まってたよ'],
      },
    ),
    Personality.fickle: IdleVoice(
      favored: {IdleTopic.hop, IdleTopic.notes},
      lines: {
        IdleTopic.musing: ['きょうは なんの きぶんかな〜', 'あ、やっぱり いまの なし！'],
        IdleTopic.greet: ['あ、きたんだ〜。……うれしくなんか ないけど！', 'おかえり〜。まってたかも？'],
      },
    ),
  };

  /// 種族だけのセリフ（Phase 4i・暫定）。性格のセリフに**足す**（初期 3 種族は今までどおり）
  static const bySpecies = <String, IdleVoice>{
    'pokke': IdleVoice(
      favored: {IdleTopic.resident},
      lines: {
        IdleTopic.musing: ['ポケットの なか、せいり しなくちゃ', 'おとどけもの、ないかな〜'],
        IdleTopic.finds: ['{mat}、ポケットに しまっておいたよ'],
        IdleTopic.hop: ['はいたつ、いってきまーす！ ……なんてね'],
      },
    ),
    'koromichi': IdleVoice(
      lines: {
        IdleTopic.musing: ['……ころ', '……ころころ'],
        IdleTopic.hop: ['……（ごろん）'],
        IdleTopic.finds: ['……{mat}、いい かたち'],
      },
    ),
    'mofuashi': IdleVoice(
      favored: {IdleTopic.nap},
      lines: {
        IdleTopic.musing: ['もふもふ、ととのえなきゃ', 'ちょっと さむいな〜。ぎゅって して？'],
        IdleTopic.nap: ['……もふぅ……（まるくなっている）'],
        IdleTopic.curiosity: ['かぜの むこうには、なにが あるのかな'],
      },
    ),
    'yomichiboshi': IdleVoice(
      lines: {
        IdleTopic.musing: ['……あかり、まだ だいじょうぶ', '……星は、ひるまも そらに いるんだよ'],
        IdleTopic.finds: ['……{area}の こと、ほしに はなしておいた'],
      },
    ),
    'chizurin': IdleVoice(
      favored: {IdleTopic.curiosity, IdleTopic.finds},
      lines: {
        IdleTopic.musing: ['……ちず、せいしょ しないと', '……ここに しるしを つけて、と'],
        IdleTopic.curiosity: ['……ちずの はしっこ、まだ まっしろ なんだ'],
        IdleTopic.finds: ['……{area}、ちずに かきたしたよ'],
      },
    ),
    'fairy': IdleVoice(
      favored: {IdleTopic.hop},
      lines: {
        IdleTopic.musing: ['ふふっ、いいこと おもいついちゃった', 'きれいな もの、ないかな〜'],
        IdleTopic.hop: ['ひらひら〜っ', 'くるっと いっかいてん！'],
      },
    ),
    'werewolf': IdleVoice(
      lines: {
        IdleTopic.musing: ['……いまの おと、なに？', '……みまわり、しておくね'],
        IdleTopic.resident: ['……{name}が いると、すこし こころづよい'],
      },
    ),
    'dwarf': IdleVoice(
      favored: {IdleTopic.musing, IdleTopic.finds},
      lines: {
        IdleTopic.musing: ['むかしむかし……あれ、どこまで はなしたっけ？', 'どうぐの ていれは だいじだよ！'],
        IdleTopic.finds: ['{mat}で、なにか つくれそう！'],
      },
    ),
  };

  /// もうすぐの楽しみ（急かさない・「歩いて」とたのまない）
  static const nearArea = ['もう少し歩いたら、新しい場所に行けるかも！', 'きりの むこう、うっすら みえてきたよ'];
  static const nearGrowth = ['もうすぐ大きくなれそう！', 'なんだか、からだが むずむずするの'];
  static const nearHatch = ['……（こつ、こつ……？）', '……（もうすぐ あえるかも）'];
  static const snack = ['この前見つけた{mat}、一緒に食べない？'];

  /// 大の仲良しになったら（ハートの話題に足す）
  static const bestPartner = ['きみと一緒にお散歩するのが大好き！', 'きみは、とくべつな ともだち！'];

  static const hungry = ['おなかが ぐう〜って なったよ', 'いいにおい、しないかなあ', 'きのみ、おちてないかな'];

  /// 話題の基本の重み
  static const weights = <IdleTopic, int>{
    IdleTopic.musing: 3,
    IdleTopic.time: 2,
    IdleTopic.yawn: 1,
    IdleTopic.nap: 1,
    IdleTopic.lookAround: 2,
    IdleTopic.hearts: 2,
    IdleTopic.notes: 1,
    IdleTopic.hop: 1,
    IdleTopic.food: 2,
    IdleTopic.resident: 2,
    IdleTopic.finds: 2,
    IdleTopic.curiosity: 1,
    IdleTopic.upcoming: 2,
  };

  static List<String> of(Personality p, IdleTopic t) =>
      voices[p]?.lines[t] ?? common[t] ?? const [];

  /// 性格のセリフ ＋ 種族だけのセリフ
  static List<String> forContext(IdleContext c, IdleTopic t) => [
    ...of(c.personality, t),
    ...?bySpecies[c.speciesId]?.lines[t],
  ];
}

/// どの話題をするか・何を言うか（純粋な関数）
class IdleTalk {
  /// 話題ごとの動き
  static IdleMotion motionOf(IdleTopic t) => switch (t) {
    IdleTopic.yawn => IdleMotion.yawn,
    IdleTopic.nap => IdleMotion.nap,
    IdleTopic.lookAround || IdleTopic.curiosity => IdleMotion.lookAround,
    IdleTopic.hearts => IdleMotion.hearts,
    IdleTopic.notes || IdleTopic.time => IdleMotion.notes,
    IdleTopic.hop => IdleMotion.hop,
    IdleTopic.food || IdleTopic.resident || IdleTopic.finds => IdleMotion.none,
    IdleTopic.upcoming => IdleMotion.hop,
    IdleTopic.greet => IdleMotion.cheer,
    IdleTopic.musing || IdleTopic.sleepTalk => IdleMotion.none,
  };

  /// いまできる話題（データがない話題は出さない）
  static List<IdleTopic> topics(IdleContext c) {
    if (c.egg) return const [IdleTopic.musing];
    if (c.sleeping) return const [IdleTopic.sleepTalk];
    final stranger = c.closeness == Closeness.stranger;
    final no = MoodManner.of(c.mood).noTopics;
    return <IdleTopic>[
      IdleTopic.musing,
      IdleTopic.time,
      IdleTopic.yawn,
      if (c.time == IdleTime.day || c.time == IdleTime.evening || c.drowsy)
        IdleTopic.nap,
      IdleTopic.lookAround,
      // 出会ったばかりは、まだハートを出さない
      if (!stranger) IdleTopic.hearts,
      IdleTopic.notes,
      IdleTopic.hop,
      if (c.favoriteFood != null) IdleTopic.food,
      if (c.residents.isNotEmpty) IdleTopic.resident,
      if (c.finds.isNotEmpty) IdleTopic.finds,
      if (c.hasUnexplored) IdleTopic.curiosity,
      if (c.nearArea || c.nearGrowth || c.snack != null) IdleTopic.upcoming,
    ].where((t) => !no.contains(t)).toList();
  }

  /// その話題で言えるセリフ（`{…}` を埋めたもの）。開発メニューの一覧・テストでも使う
  static List<String> lines(IdleContext c, IdleTopic t) {
    if (c.egg) return c.nearGrowth ? IdleLines.nearHatch : IdleLines.egg;
    switch (t) {
      case IdleTopic.time:
        return IdleLines.time[c.time]!;
      case IdleTopic.greet:
        final away = c.away;
        final base = IdleLines.forContext(c, t);
        return away != null && away >= IdleRules.longAway
            ? [...IdleLines.longAway, ...base]
            : base;
      case IdleTopic.musing:
        // 機嫌が顔に出ているときは、その気持ちのことば（「あそぼ！」などを言わない）
        if (PetLines.forMood(c.mood) case final own?) {
          return [...own, if (c.mood == PetMood.hungry) ...IdleLines.hungry];
        }
        final low = c.closeness.index <= Closeness.warming.index;
        return [
          ...IdleLines.forContext(c, t),
          if (low) ...IdleLines.musingShy,
          if (c.hungry) ...IdleLines.hungry,
        ];
      case IdleTopic.food:
        final f = c.favoriteFood;
        if (f == null) return const [];
        return [
          for (final l in IdleLines.forContext(c, t))
            // 元気のないときは、はしゃいだ言い方にしない
            (MoodManner.of(c.mood).lively || c.mood == PetMood.stuffed
                    ? l
                    : l.replaceAll('、だいすき！ また ', '、また '))
                .replaceAll('{food}', f),
        ];
      case IdleTopic.resident:
        return [
          for (final r in c.residents)
            if (r.egg)
              '${r.name}、まだ たまごの なか かな'
            else
              for (final l in IdleLines.forContext(c, t))
                l.replaceAll('{name}', r.name),
        ];
      case IdleTopic.finds:
        return [
          // 新しい 3 件まで
          for (final f in c.finds.take(3))
            for (final l in [
              ...IdleLines.forContext(c, t),
              if (!f.byMe) '{who}が {mat}を みつけたんだって',
            ])
              l
                  .replaceAll('{mat}', f.materialName)
                  .replaceAll('{area}', f.areaName)
                  .replaceAll('{who}', f.finderName),
        ];
      case IdleTopic.upcoming:
        return [
          if (c.nearArea) ...IdleLines.nearArea,
          if (c.nearGrowth) ...IdleLines.nearGrowth,
          if (c.snack case final s?)
            for (final l in IdleLines.snack) l.replaceAll('{mat}', s),
        ];
      case IdleTopic.hearts:
        return [
          ...IdleLines.forContext(c, t),
          if (c.bestPartner) ...IdleLines.bestPartner,
        ];
      default:
        return IdleLines.forContext(c, t);
    }
  }

  /// つぎのふるまいを選ぶ。
  ///
  /// - [recent]：最近言ったセリフ（古い順。だまっていた回は空）。くり返さない。
  ///   言えることばが残っていなければ、動きだけにする
  /// - [lastTopic]：前の話題（同じ話題を続けない）
  /// - [force]：開発メニューから話題を決める（できない話題ならふつうに選ぶ）
  static IdleBeat pick(
    IdleContext c,
    Random r, {
    Iterable<String> recent = const [],
    IdleTopic? lastTopic,
    IdleTopic? force,
  }) {
    final available = topics(c);
    final heard = recent.toList();
    final recentSet = heard.toSet();
    bool hasNew(IdleTopic t) => lines(c, t).any((l) => !recentSet.contains(l));
    IdleTopic topic;
    if (force != null &&
        (available.contains(force) ||
            (force == IdleTopic.greet && !c.egg && !c.sleeping))) {
      topic = force;
    } else {
      final others = available.length > 1
          ? available.where((t) => t != lastTopic).toList()
          : available;
      // まだ言っていないことばがある話題から選ぶ
      final fresh = others.where(hasNew).toList();
      final pool = fresh.isEmpty ? others : fresh;
      final favored = {
        ...?IdleLines.voices[c.personality]?.favored,
        ...?IdleLines.bySpecies[c.speciesId]?.favored,
      };
      final more = MoodManner.of(c.mood).moreTopics;
      final weighted = [
        for (final t in pool)
          for (
            var i = 0;
            i <
                ((IdleLines.weights[t] ?? 1) + (more[t] ?? 0)) *
                    (favored.contains(t) ? 2 : 1) *
                    (c.drowsy && (t == IdleTopic.yawn || t == IdleTopic.nap)
                        ? IdleRules.drowsyTimes
                        : 1);
            i++
          )
            t,
      ];
      topic = weighted[r.nextInt(weighted.length)];
    }
    final all = lines(c, topic);
    final fresh = all.where((l) => !recentSet.contains(l)).toList();
    // 全部言ったあとは、しばらくたった物だけ（開発メニューからは、いつでも）
    final just = heard.reversed.take(IdleRules.sameAgain).toSet();
    final from = fresh.isNotEmpty
        ? fresh
        : force != null
        ? all
        : all.where((l) => !just.contains(l)).toList();
    final line = from.isEmpty ? '' : from[r.nextInt(from.length)];
    final motion = c.egg
        ? IdleMotion.lookAround
        : c.sleeping
        ? IdleMotion.none
        : MoodManner.of(c.mood).motion(motionOf(topic));
    return IdleBeat(topic, motion, line);
  }
}
