import 'dart:math';

import 'package:flutter/foundation.dart';

import '../island/island.dart';
import 'growth.dart';
import 'idle_talk.dart';
import 'mood.dart';
import 'personality.dart';
import 'scene.dart';
import 'species.dart';

// ホームの暮らし（Phase 6-6・暫定。報告書123）。
//
// ペットが歩く・しぐさをする・背景の生き物に反応する・仲間が遊びに来る、の**決まりだけ**を
// ここに置く（純粋な関数とデータ。描画・タイマーは presentation の HomeStage）。
//
// - 見た目だけ。保存データ・なかよし度・満腹度・育成には一切触れない
// - ごほうびはない（眺めつづけることを義務にしない）
// - セリフの頻度はこれまでどおり [IdleRules]。ここで増やさない

/// 小さなしぐさ（その場で 1〜2 秒）
enum PetGesture {
  /// 首をかしげる
  tilt(900),

  /// きょろきょろする
  lookAround(2000),

  /// 小さくはねる
  hop(520),

  /// のびをする
  stretch(1500),

  /// ちょこんと身をかがめる
  crouch(1800),

  /// うえを見る
  lookUp(1700),

  /// 体をゆらす（はなうた）
  sway(2200),

  /// うなずく
  nod(800),

  /// 身ぶるい
  shiver(600);

  const PetGesture(this.ms);
  final int ms;
}

/// 比較的大きな行動（場所が変わる）
enum HomeMove {
  /// となりへ とことこ
  stroll,

  /// 行って、立ち止まって、もどる
  pace,

  /// かけまわる
  dash,

  /// まんなか・手前へ来て、こちらを見る
  comeClose,

  /// すこし奥へ行く
  wanderOff,

  /// 立ち止まって、向きを変えてあたりを見る
  turnAround,

  /// 座ってくつろぐ（座った絵があるすがただけ）
  sit,
}

/// 背景の生き物・空の変化
enum Critter { butterfly, leaf, firefly, shootingStar }

/// 背景の世界（空が見えるか・何が似合うか）
enum HomeWorld {
  meadow(sky: true, leaf: 0xFFA9CF5A),
  autumn(sky: true, leaf: 0xFFF2A27A),
  forest(sky: false, leaf: 0xFF8FBF4D);

  const HomeWorld({required this.sky, required this.leaf});

  /// 空が開けている（雲・流れ星を出せる）
  final bool sky;

  /// 落ち葉の色
  final int leaf;

  static HomeWorld of(String speciesId) => switch (speciesId) {
    'ashipo' => autumn,
    'arukinoko' => forest,
    _ => meadow,
  };
}

/// 背景の生き物への反応
enum CritterReaction {
  /// 追いかける
  chase,

  /// 目で追う
  watch,

  /// すこし離れて、ようすを見る
  stepBack,

  /// うなずくだけ・気にしない
  ignore,
}

/// 地面をタップしたとき
enum CallResponse {
  /// はしって来る
  run,

  /// 歩いて来る
  walk,

  /// とちゅうまで来る（まだ慣れていない）
  halfway,
}

/// 性格 1 つ分の、ホームでのふるまい
@immutable
class HomeTemper {
  const HomeTemper({
    required this.gestures,
    required this.moves,
    this.pace = 1,
    this.gap = 1,
    this.reactions = const {CritterReaction.watch: 1},
  });

  /// よくするしぐさ（重み）
  final Map<PetGesture, int> gestures;

  /// よくする行動（重み）
  final Map<HomeMove, int> moves;

  /// 歩く速さ（種族の速さに掛ける）
  final double pace;

  /// 行動の間隔（1 = ふつう。大きいほど、のんびり）
  final double gap;

  final Map<CritterReaction, int> reactions;
}

class HomeLife {
  // ---- 間隔（暫定。調整はここだけ） ----
  static const gestureMin = Duration(seconds: 5);
  static const gestureMax = Duration(seconds: 15);
  static const moveMin = Duration(seconds: 10);
  static const moveMax = Duration(seconds: 30);

  /// 背景の生き物は、いない時間のほうを長くする
  static const critterMin = Duration(seconds: 25);
  static const critterMax = Duration(seconds: 60);

  /// 雲と雲のあいだ
  static const cloudMin = Duration(seconds: 15);
  static const cloudMax = Duration(seconds: 50);

  /// 仲間が遊びに来る間隔（最初の 1 回は早め）
  static const firstVisitMin = Duration(seconds: 50);
  static const firstVisitMax = Duration(seconds: 100);
  static const visitMin = Duration(seconds: 150);
  static const visitMax = Duration(seconds: 300);

  /// 座っている時間
  static const sitMin = Duration(seconds: 8);
  static const sitMax = Duration(seconds: 14);

  /// なでる・ごはんなどの操作のあと、自分からは動かない時間
  static const quietAfterUser = Duration(seconds: 6);

  static const tempers = <Personality, HomeTemper>{
    Personality.friendly: HomeTemper(
      gestures: {
        PetGesture.hop: 3,
        PetGesture.tilt: 3,
        PetGesture.lookAround: 2,
        PetGesture.nod: 2,
        PetGesture.sway: 2,
        PetGesture.stretch: 1,
        PetGesture.lookUp: 1,
      },
      moves: {
        HomeMove.sit: 3,
        HomeMove.stroll: 3,
        HomeMove.comeClose: 3,
        HomeMove.dash: 2,
        HomeMove.pace: 2,
        HomeMove.turnAround: 1,
      },
      pace: 1.1,
      gap: 0.85,
      reactions: {CritterReaction.chase: 3, CritterReaction.watch: 2},
    ),
    Personality.clingy: HomeTemper(
      gestures: {
        PetGesture.sway: 3,
        PetGesture.tilt: 3,
        PetGesture.hop: 2,
        PetGesture.nod: 2,
        PetGesture.crouch: 1,
        PetGesture.stretch: 1,
      },
      moves: {
        HomeMove.sit: 2,
        HomeMove.comeClose: 5,
        HomeMove.stroll: 2,
        HomeMove.dash: 2,
        HomeMove.pace: 2,
      },
      pace: 1.1,
      gap: 0.9,
      reactions: {CritterReaction.chase: 2, CritterReaction.watch: 2},
    ),
    Personality.easygoing: HomeTemper(
      gestures: {
        PetGesture.sway: 4,
        PetGesture.crouch: 3,
        PetGesture.lookUp: 3,
        PetGesture.stretch: 2,
        PetGesture.tilt: 1,
      },
      moves: {
        HomeMove.sit: 4,
        HomeMove.stroll: 3,
        HomeMove.turnAround: 3,
        HomeMove.wanderOff: 2,
        HomeMove.comeClose: 1,
      },
      pace: 0.75,
      gap: 1.25,
      reactions: {CritterReaction.watch: 4, CritterReaction.ignore: 1},
    ),
    Personality.shy: HomeTemper(
      gestures: {
        PetGesture.crouch: 3,
        PetGesture.tilt: 2,
        PetGesture.lookAround: 2,
        PetGesture.sway: 2,
        PetGesture.shiver: 1,
      },
      moves: {
        HomeMove.sit: 3,
        HomeMove.wanderOff: 3,
        HomeMove.stroll: 2,
        HomeMove.turnAround: 2,
        HomeMove.comeClose: 1,
      },
      pace: 0.85,
      gap: 1.15,
      reactions: {CritterReaction.watch: 3, CritterReaction.stepBack: 2},
    ),
    Personality.wary: HomeTemper(
      gestures: {
        PetGesture.lookAround: 4,
        PetGesture.tilt: 2,
        PetGesture.shiver: 1,
        PetGesture.crouch: 1,
      },
      moves: {
        HomeMove.sit: 1,
        HomeMove.turnAround: 3,
        HomeMove.wanderOff: 3,
        HomeMove.pace: 2,
        HomeMove.stroll: 2,
      },
      gap: 1.05,
      reactions: {CritterReaction.stepBack: 3, CritterReaction.watch: 2},
    ),
    Personality.cool: HomeTemper(
      gestures: {
        PetGesture.lookUp: 3,
        PetGesture.lookAround: 2,
        PetGesture.stretch: 2,
        PetGesture.nod: 1,
        PetGesture.tilt: 1,
      },
      moves: {
        HomeMove.sit: 3,
        HomeMove.turnAround: 3,
        HomeMove.stroll: 3,
        HomeMove.wanderOff: 2,
      },
      pace: 0.9,
      gap: 1.2,
      reactions: {CritterReaction.watch: 3, CritterReaction.ignore: 2},
    ),
    Personality.fickle: HomeTemper(
      gestures: {
        PetGesture.hop: 3,
        PetGesture.lookAround: 2,
        PetGesture.sway: 2,
        PetGesture.stretch: 2,
        PetGesture.shiver: 1,
        PetGesture.crouch: 1,
      },
      moves: {
        HomeMove.sit: 1,
        HomeMove.dash: 3,
        HomeMove.pace: 3,
        HomeMove.stroll: 2,
        HomeMove.comeClose: 1,
        HomeMove.wanderOff: 1,
      },
      pace: 1.15,
      gap: 0.85,
      reactions: {
        CritterReaction.chase: 3,
        CritterReaction.watch: 1,
        CritterReaction.ignore: 1,
      },
    ),
  };

  static HomeTemper temper(Personality p) => tempers[p]!;

  /// 歩く速さ（1 秒に、自分の大きさの何倍進むか）。種族の歩き方・段階・性格で変わる
  static double speed(IdleStyle idle, GrowthStage stage, Personality p) {
    final base = switch (idle) {
      IdleStyle.hop => 0.34,
      IdleStyle.waddle => 0.28,
      IdleStyle.float => 0.26,
      IdleStyle.roll => 0.24,
      IdleStyle.sway => 0.2,
    };
    final young = stage == GrowthStage.baby ? 0.85 : 1.0;
    return base * young * temper(p).pace;
  }

  /// [min]〜[max] のあいだ。のんびりな子ほど長めに寄せる（範囲は超えない）
  static Duration gapFor(
    Random r,
    Duration min,
    Duration max, {
    double scale = 1,
  }) {
    final ms = IdleRules.nextGap(r, min: min, max: max).inMilliseconds * scale;
    return Duration(
      milliseconds: ms.round().clamp(min.inMilliseconds, max.inMilliseconds),
    );
  }

  static T weighted<T>(Random r, Map<T, int> weights) {
    final sum = weights.values.fold(0, (a, b) => a + b);
    var n = r.nextInt(sum);
    for (final e in weights.entries) {
      n -= e.value;
      if (n < 0) return e.key;
    }
    return weights.keys.last;
  }

  /// つぎのしぐさ。[last] と同じものは続けない
  static PetGesture gesture(
    Random r,
    Personality p,
    Closeness c, {
    PetGesture? last,
    bool drowsy = false,
    PetMood mood = PetMood.normal,
  }) {
    final manner = MoodManner.of(mood);
    var w = {...temper(p).gestures};
    // 仲良くなるほど、うれしそうな動きがふえる。慣れないうちは、あたりを気にする
    if (c.index >= Closeness.friend.index) {
      w[PetGesture.hop] = (w[PetGesture.hop] ?? 0) + 1;
      w[PetGesture.nod] = (w[PetGesture.nod] ?? 0) + 1;
    } else if (c == Closeness.stranger) {
      w[PetGesture.lookAround] = (w[PetGesture.lookAround] ?? 0) + 2;
    }
    if (drowsy) {
      w.remove(PetGesture.hop);
      w[PetGesture.crouch] = (w[PetGesture.crouch] ?? 0) + 3;
      w[PetGesture.stretch] = (w[PetGesture.stretch] ?? 0) + 2;
    }
    w = MoodManner.adjust(w, manner.noGestures, manner.moreGestures);
    if (w.length > 1) w.remove(last);
    return weighted(r, w);
  }

  /// つぎの行動。[last] と同じものは続けない。[canSit]：座った絵があるか
  static HomeMove move(
    Random r,
    Personality p,
    Closeness c, {
    HomeMove? last,
    bool drowsy = false,
    bool canSit = false,
    PetMood mood = PetMood.normal,
  }) {
    final manner = MoodManner.of(mood);
    var w = {...temper(p).moves};
    // 仲良くなるほど、そばへ来る。出会ったばかりは、少し離れている
    final close = w[HomeMove.comeClose] ?? 0;
    switch (c) {
      case Closeness.stranger:
        w.remove(HomeMove.comeClose);
        w[HomeMove.wanderOff] = (w[HomeMove.wanderOff] ?? 0) + 2;
      case Closeness.warming:
        break;
      case Closeness.friend:
        w[HomeMove.comeClose] = close + 1;
      case Closeness.bestFriend:
        w[HomeMove.comeClose] = close + 3;
    }
    if (drowsy) {
      w.remove(HomeMove.dash);
      w[HomeMove.sit] = (w[HomeMove.sit] ?? 0) + 2;
    }
    w = MoodManner.adjust(w, manner.noMoves, manner.moreMoves);
    if (!canSit) w.remove(HomeMove.sit);
    if (w.length > 1) w.remove(last);
    return weighted(r, w);
  }

  /// 地面をタップして呼ばれたとき
  /// [mood]：はしゃげない機嫌なら歩いて、すねているなら途中まで（呼べば、いつでも来る）
  static CallResponse call(
    Personality p,
    Closeness c, {
    PetMood mood = PetMood.normal,
  }) {
    if (mood == PetMood.sulking || mood == PetMood.crabby) {
      return CallResponse.halfway;
    }
    if (c == Closeness.stranger &&
        (p == Personality.wary ||
            p == Personality.shy ||
            p == Personality.cool)) {
      return CallResponse.halfway;
    }
    final eager =
        p == Personality.friendly ||
        p == Personality.clingy ||
        p == Personality.fickle;
    return MoodManner.of(mood).playful &&
            (eager && c != Closeness.stranger || c == Closeness.bestFriend)
        ? CallResponse.run
        : CallResponse.walk;
  }

  // ---- 背景 ----

  /// 時間帯・世界に合う、つぎの生き物
  static Critter critter(Random r, IdleTime t, HomeWorld w) => switch (t) {
    IdleTime.morning => weighted(r, const {
      Critter.butterfly: 4,
      Critter.leaf: 1,
    }),
    IdleTime.day => weighted(r, {
      Critter.butterfly: 4,
      Critter.leaf: w == HomeWorld.meadow ? 1 : 2,
    }),
    IdleTime.evening => Critter.leaf,
    IdleTime.night => weighted(r, {
      Critter.firefly: 4,
      if (w.sky) Critter.shootingStar: 1,
    }),
  };

  static CritterReaction react(
    Random r,
    Personality p,
    Critter c, {
    PetMood mood = PetMood.normal,
  }) {
    final x = weighted(r, temper(p).reactions);
    // 流れ星・ほたるは追いかけない（夜は静かに）
    final quiet =
        c == Critter.shootingStar ||
        c == Critter.firefly ||
        !MoodManner.of(mood).playful;
    return quiet && x == CritterReaction.chase ? CritterReaction.watch : x;
  }
}

// -----------------------------------------------------------------------------
// 仲間が遊びに来る（Phase 6-6c）

/// 一緒にすること
enum VisitPlay {
  /// 一緒にはねる
  jumpTogether,

  /// 追いかけっこ
  tag,

  /// ならんでゆれる（はなうた）
  humming,

  /// 眺め合う・ならんで景色を見る
  gaze,

  /// 一緒にうとうとする
  napTogether,

  /// 距離を取る・困る
  keepDistance,
}

/// 1 回分の訪問
@immutable
class VisitPlan {
  const VisitPlan({
    required this.play,
    required this.hostLine,
    required this.guestLine,
  });
  final VisitPlay play;

  /// パートナーのひとこと（寝ているときは空）
  final String hostLine;

  /// 遊びに来た子のひとこと
  final String guestLine;
}

class VisitRules {
  /// 遊びに来られる子：パートナー以外・たまご以外（育成中の子も、島で暮らす子も）
  static List<PetGrowth> candidates(String partnerId, List<PetGrowth> pets) => [
    for (final p in pets)
      if (p.id != partnerId && !p.isPartner && p.stage != GrowthStage.egg) p,
  ];

  /// だれが来るか。前に来た子（[last]）は、ほかにいれば選ばない
  static PetGrowth? pick(
    Random r,
    String partnerId,
    List<PetGrowth> pets, {
    String? last,
  }) {
    var list = candidates(partnerId, pets);
    if (list.length > 1) list = [...list.where((p) => p.id != last)];
    return list.isEmpty ? null : list[r.nextInt(list.length)];
  }

  static const _lively = {
    Personality.friendly,
    Personality.clingy,
    Personality.fickle,
  };

  static VisitPlay play(
    Random r, {
    required Personality host,
    required Personality guest,
    required IslandCompat? compat,
    bool asleep = false,
    bool night = false,
    PetMood mood = PetMood.normal,
  }) {
    if (asleep) return VisitPlay.napTogether;
    if (compat == IslandCompat.dekoboko) return VisitPlay.keepDistance;
    final w = <VisitPlay, int>{VisitPlay.gaze: 1, VisitPlay.humming: 1};
    void add(VisitPlay p, int n) => w[p] = (w[p] ?? 0) + n;
    for (final p in [host, guest]) {
      if (_lively.contains(p)) {
        add(VisitPlay.jumpTogether, 2);
        add(VisitPlay.tag, 1);
      } else {
        add(VisitPlay.gaze, 2);
      }
      if (p == Personality.easygoing || p == Personality.clingy) {
        add(VisitPlay.napTogether, 1);
      }
    }
    if (compat == IslandCompat.nakayoshi) {
      add(VisitPlay.jumpTogether, 3);
      add(VisitPlay.tag, 2);
      add(VisitPlay.humming, 1);
    }
    if (night) {
      // 夜は静かに
      w
        ..remove(VisitPlay.tag)
        ..remove(VisitPlay.jumpTogether);
      add(VisitPlay.napTogether, 2);
    }
    // パートナーの機嫌に合わない遊びはしない（となりで眺める・ゆれる・ひとやすみは残る）
    final manner = MoodManner.of(mood);
    if (!manner.playful) {
      w
        ..remove(VisitPlay.tag)
        ..remove(VisitPlay.jumpTogether);
    }
    if (!manner.lively) w.remove(VisitPlay.humming);
    if (mood == PetMood.sleepy || mood == PetMood.waking) {
      add(VisitPlay.napTogether, 2);
    } else if (!manner.warm) {
      w.remove(VisitPlay.napTogether);
    }
    return HomeLife.weighted(r, w);
  }

  static const _host = <VisitPlay, List<String>>{
    VisitPlay.jumpTogether: ['{name}、いっしょに ぴょん！', '{name}だ！ あそぼ！'],
    VisitPlay.tag: ['{name}、まてまて〜', 'おいかけっこ しよ！'],
    VisitPlay.humming: ['{name}と うたうの、すき', 'ふんふふ〜ん♪ いっしょだね'],
    VisitPlay.gaze: ['{name}、いらっしゃい', 'となり、あいてるよ'],
    VisitPlay.napTogether: ['{name}も ねむいの？', 'いっしょに ひとやすみ……'],
    VisitPlay.keepDistance: ['{name}……ど、どうも……', 'えっと……なに はなそう……'],
  };

  static const _guest = <VisitPlay, List<String>>{
    VisitPlay.jumpTogether: ['きたよ〜！', 'わーい！'],
    VisitPlay.tag: ['こっちだよ〜', 'つかまらないよ〜'],
    VisitPlay.humming: ['らんらん♪', 'いい きもち〜'],
    VisitPlay.gaze: ['ここ、いい ながめ', '……のんびりだね'],
    // 寝息は言わない（まだ起きているあいだに出るため）
    VisitPlay.napTogether: ['ふぁ……ねむいね', 'おじゃましまぁす……'],
    VisitPlay.keepDistance: ['……こ、こんにちは', 'とおりかかった だけ、だよ'],
  };

  /// 性格で変わる、距離があるときのパートナーのひとこと
  static const _apart = <Personality, List<String>>{
    Personality.friendly: ['{name}、ちょっと きんちょうする〜', 'うーん、なかよく なれるかな？'],
    Personality.easygoing: ['……{name}、げんきだねぇ', 'ぼくは ここで のんびり するね〜'],
    Personality.cool: ['……なんだ、{name}か', '……すきに すれば'],
    Personality.wary: ['……{name}、ちかい', '……そこまで'],
    Personality.shy: ['は、はずかしい……', '……（もじもじ）'],
  };

  static VisitPlan plan(
    Random r, {
    required VisitPlay play,
    required Personality host,
    required String guestName,
    bool hostAsleep = false,
    PetMood mood = PetMood.normal,
  }) {
    // すねているときは、パートナーは何も言わない
    final silent =
        hostAsleep || mood == PetMood.sulking || mood == PetMood.crabby;
    final h = play == VisitPlay.keepDistance
        ? _apart[host] ?? _host[play]!
        : _host[play]!;
    final g = _guest[play]!;
    return VisitPlan(
      play: play,
      hostLine: silent
          ? ''
          : h[r.nextInt(h.length)].replaceAll('{name}', guestName),
      guestLine: hostAsleep ? '……ねてるね' : g[r.nextInt(g.length)],
    );
  }
}
