import 'package:flutter/foundation.dart';

import 'face_whim.dart';
import 'home_life.dart';
import 'idle_talk.dart';
import 'mood.dart';
import 'pet_assets.dart';
import 'pet_lines.dart';

// ホームの演出（シーン）の決まり（Phase 6-7・暫定。報告書125・126）。
//
// 表情・動作・セリフ・記号は、ばらばらに決めず、1 つの [PetScene] にまとめて、同時に 1 つだけ出す
// （出す・終わらせるのは presentation の SceneDirector）。ここには決まりだけを置く（純粋な関数とデータ）。
//
// - 見た目だけ。満腹度・睡眠・なかよし度・歩数・報酬・保存データには触れない
// - 重要なお知らせ（おみやげ・報酬・発見・進化・目標）は、ここでは扱わない
//   （ダイアログ・お知らせカード・画面の下の表示が、別に受け持つ。セリフの時間では消えない）

/// 演出の強さ（上ほど強い）。強い演出の途中に、弱い演出は始まらない
enum SceneRank {
  /// 食べている最中（食べおわるまで、ほかの反応をはさまない）
  eating,

  /// 操作への反応（なでる・ごはんの感想・ごほうび）
  user,

  /// 仲間の訪問
  visit,

  /// 自発的なひとこと・しぐさ
  idle,

  /// いまの状態のひとこと（おなかすいた・ねむい など）
  state,
}

/// 演出 1 つ分
@immutable
class PetScene {
  const PetScene(
    this.rank, {
    this.line = '',
    this.atLeast = Duration.zero,
    bool? still,
  }) : _still = still;
  final bool? _still;

  /// この演出の間は、歩かない（食べる・操作への反応は、いつもその場で）
  bool get still => _still ?? rank.index <= SceneRank.user.index;
  final SceneRank rank;

  /// ひとこと（空なら、何も言わない）
  final String line;

  /// 表情・動きに必要な長さ
  final Duration atLeast;

  /// この演出の長さ。セリフ・表情は、ここで一緒に終わる
  Duration length({bool slow = false}) {
    final talk = SceneRules.talkFor(line, slow: slow);
    return talk > atLeast ? talk : atLeast;
  }
}

class SceneRules {
  // ---- セリフの長さ（暫定。調整はここだけ） ----
  static const talkMin = Duration(seconds: 3);
  static const talkMax = Duration(seconds: 6);

  /// セリフを出しておく時間：2.5 秒 ＋ 1 文字 0.1 秒（3〜6 秒）。
  /// [slow]：読み上げを使っているときは 2 倍
  static Duration talkFor(String line, {bool slow = false}) {
    if (line.isEmpty) return Duration.zero;
    final ms = (2500 + line.length * 100).clamp(
      talkMin.inMilliseconds,
      talkMax.inMilliseconds,
    );
    return Duration(milliseconds: slow ? ms * 2 : ms);
  }

  /// 状態（時間で変わる：眠る・起きる・機嫌がなおる）を数えなおす間隔。ホームが見えているときだけ
  static const checkEvery = Duration(seconds: 10);

  /// [now] の途中に [next] を始めてよいか。同じ強さなら新しいほう。食べている最中だけは待つ
  static bool canReplace(SceneRank? now, SceneRank next) =>
      now == null || now != SceneRank.eating && next.index <= now.index;

  /// 状態のひとことに添える記号（顔の絵がまだなくても、気持ちが伝わるように）
  static String? symbol(PetMood m) => switch (m) {
    PetMood.hungry => '💧',
    PetMood.grumpy => '…',
    PetMood.sulking || PetMood.crabby => '💢',
    PetMood.sleepy || PetMood.waking => '〜',
    _ => null,
  };
}

/// 状態ごとの、自分からするふるまいの向き・不向き。
///
/// 禁止は「はっきり矛盾するもの」だけ。ほかは、出やすさを変える（どの状態でも、数種類の
/// 行動が残るようにして、単調にしない）。性格の重み（[HomeTemper]）に、足し引きする
@immutable
class MoodManner {
  const MoodManner({
    this.playful = true,
    this.warm = true,
    this.lively = true,
    this.pace = 1,
    this.gap = 1,
    this.noTopics = const {},
    this.noMoves = const {},
    this.noGestures = const {},
    this.moreTopics = const {},
    this.moreMoves = const {},
    this.moreGestures = const {},
  });

  /// はねる・走る・追いかけるなど、はしゃいだ動きをしてよい
  final bool playful;

  /// ハート・あまえる・うれしそうな顔をしてよい
  final bool warm;

  /// はなうた（♪）・「あそぼ！」など、楽しそうなことばを言ってよい
  final bool lively;

  /// 歩く速さ・行動の間隔（1 = ふつう）
  final double pace;
  final double gap;

  final Set<IdleTopic> noTopics;
  final Set<HomeMove> noMoves;
  final Set<PetGesture> noGestures;
  final Map<IdleTopic, int> moreTopics;
  final Map<HomeMove, int> moreMoves;
  final Map<PetGesture, int> moreGestures;

  static const _plain = MoodManner();

  static const _merryTopics = {
    IdleTopic.hop,
    IdleTopic.notes,
    IdleTopic.hearts,
    IdleTopic.upcoming,
  };

  /// すねている・起こされて不機嫌：離れて、そっぽを向く。でも歩くし、あたりも眺める
  static const _cross = MoodManner(
    playful: false,
    warm: false,
    lively: false,
    pace: 0.9,
    gap: 1.1,
    noTopics: {
      ..._merryTopics,
      IdleTopic.resident,
      IdleTopic.food,
      IdleTopic.finds,
      IdleTopic.curiosity,
      IdleTopic.time,
      IdleTopic.nap,
      IdleTopic.yawn,
    },
    noMoves: {HomeMove.dash, HomeMove.comeClose},
    noGestures: {PetGesture.hop, PetGesture.sway, PetGesture.nod},
    moreTopics: {IdleTopic.lookAround: 2},
    moreMoves: {
      HomeMove.wanderOff: 3,
      HomeMove.turnAround: 3,
      HomeMove.stroll: 1,
      HomeMove.sit: 2,
    },
    moreGestures: {
      PetGesture.lookAround: 2,
      PetGesture.shiver: 1,
      PetGesture.crouch: 1,
    },
  );

  static const _by = <PetMood, MoodManner>{
    PetMood.great: MoodManner(
      pace: 1.1,
      gap: 0.9,
      moreTopics: {IdleTopic.hop: 1, IdleTopic.notes: 2, IdleTopic.hearts: 1},
      moreMoves: {HomeMove.dash: 1, HomeMove.comeClose: 1},
      moreGestures: {PetGesture.hop: 1, PetGesture.sway: 1},
    ),
    // おなかぺこぺこ：食べ物をさがして歩く・座りこむ。食べ物の話がふえる
    PetMood.hungry: MoodManner(
      playful: false,
      lively: false,
      warm: false,
      pace: 0.85,
      gap: 1.1,
      noTopics: {..._merryTopics, IdleTopic.resident, IdleTopic.nap},
      noMoves: {HomeMove.dash},
      noGestures: {PetGesture.hop, PetGesture.sway},
      moreTopics: {IdleTopic.food: 2, IdleTopic.lookAround: 1},
      moreMoves: {HomeMove.sit: 2, HomeMove.pace: 1, HomeMove.turnAround: 1},
      moreGestures: {PetGesture.lookAround: 2, PetGesture.crouch: 2},
    ),
    // ちょっと不機嫌（かまってほしい）：そばには来る。はしゃがない
    PetMood.grumpy: MoodManner(
      playful: false,
      lively: false,
      warm: false,
      noTopics: {..._merryTopics, IdleTopic.resident},
      noMoves: {HomeMove.dash},
      noGestures: {PetGesture.hop, PetGesture.sway},
      moreTopics: {IdleTopic.lookAround: 1},
      moreMoves: {HomeMove.wanderOff: 2, HomeMove.turnAround: 2},
      moreGestures: {PetGesture.lookAround: 2, PetGesture.tilt: 1},
    ),
    // おなかいっぱい：ごきげんだけど、ゆっくり。走らない・食べ物をほしがらない
    PetMood.stuffed: MoodManner(
      playful: false,
      pace: 0.7,
      gap: 1.15,
      noTopics: {IdleTopic.food, IdleTopic.hop, IdleTopic.upcoming},
      noMoves: {HomeMove.dash},
      noGestures: {PetGesture.hop},
      moreTopics: {IdleTopic.yawn: 1, IdleTopic.nap: 1},
      moreMoves: {HomeMove.sit: 4},
      moreGestures: {
        PetGesture.sway: 2,
        PetGesture.stretch: 1,
        PetGesture.crouch: 1,
      },
    ),
    PetMood.sleepy: _drowsy,
    PetMood.waking: _drowsy,
    PetMood.crabby: _cross,
    PetMood.sulking: _cross,
  };

  static const _drowsy = MoodManner(
    playful: false,
    lively: false,
    pace: 0.7,
    gap: 1.15,
    noTopics: {..._merryTopics, IdleTopic.curiosity},
    noMoves: {HomeMove.dash},
    noGestures: {PetGesture.hop, PetGesture.nod},
    moreMoves: {HomeMove.sit: 3, HomeMove.turnAround: 1},
    moreGestures: {PetGesture.stretch: 3, PetGesture.crouch: 2},
  );

  static MoodManner of(PetMood m) => _by[m] ?? _plain;

  /// この状態で、その動きをしてよいか。だめなら、セリフだけにする
  IdleMotion motion(IdleMotion m) => switch (m) {
    IdleMotion.notes when !lively => IdleMotion.none,
    IdleMotion.hearts when !warm => IdleMotion.none,
    IdleMotion.hop when !playful => IdleMotion.none,
    // おでむかえ：はしゃげないときは、こちらを見るだけ
    IdleMotion.cheer when !playful || !warm => IdleMotion.none,
    _ => m,
  };

  /// [weights] に、この状態の向き・不向きを足し引きする
  static Map<T, int> adjust<T>(
    Map<T, int> weights,
    Set<T> no,
    Map<T, int> more,
  ) {
    if (no.isEmpty && more.isEmpty) return weights;
    final w = {...weights};
    more.forEach((k, v) => w[k] = (w[k] ?? 0) + v);
    w.removeWhere((k, _) => no.contains(k));
    return w;
  }
}

/// セリフの意味（セリフと状態・絵が合っているかを、自動で確かめるため）
enum LineSense { sleeping, drowsy, hungry, full, merry, cross, plain }

/// 組み合わせの検査（テスト・開発用）。
///
/// [conflict] は**論理の矛盾**（あってはいけない）。[missingArt] は**絵が足りないための見た目の課題**
/// （決まりは合っているが、その表情の絵がまだない）。2 つを混ぜない
class SceneCheck {
  static final _sleeping = RegExp('すぅ|zzz|おひるね中|ねごと|おやすみ……');
  static final _drowsy = RegExp('ふぁ|ふわぁ|ねむ|むにゃ|うとうと');
  static final _hungry = RegExp('おなかすいた|おなかが|なにか食べたい|いいにおい|きのみ、おち|たべたいな');
  static final _full = RegExp('おなか ぱんぱん|おなかいっぱい|ごはん、いらない');
  static final _merry = RegExp(
    'あそぼ|わくわく|るんるん|ふんふふ|♪|ぴょん|だいすき！|しあわせ|わーい|うれしい！|大好き|すき すき',
  );
  static final _cross = RegExp('ぷい|そっとして|むむ|むぅ|ねたかった|ふーんだ|ゆるす|ねむいのに');

  static LineSense sense(String line) {
    // 寝言・寝息を先に見る（「えへへ（ねごと）」は、楽しい話ではない）
    for (final (r, s) in [
      (_sleeping, LineSense.sleeping),
      (_full, LineSense.full),
      (_hungry, LineSense.hungry),
      (_cross, LineSense.cross),
      (_drowsy, LineSense.drowsy),
      (_merry, LineSense.merry),
    ]) {
      if (r.hasMatch(line)) return s;
    }
    return LineSense.plain;
  }

  /// 自発的な演出の、論理の矛盾（なければ null）
  static String? conflict({
    required PetMood mood,
    required String line,
    required bool eyesClosed,
    required bool moving,
    bool running = false,
    bool eating = false,
  }) {
    final m = MoodManner.of(mood);
    final s = sense(line);
    final asleep = mood == PetMood.asleep;
    if (asleep && moving) return '寝ているのに歩いている';
    if (asleep && !eyesClosed) return '寝ているのに目が開いている';
    if (asleep && line.isNotEmpty && s == LineSense.merry) {
      return '寝ているのに楽しそうなことば';
    }
    if (!eyesClosed && s == LineSense.sleeping) return '起きているのに寝息';
    if (eyesClosed && moving) return '目を閉じて歩いている';
    if (eating && moving) return '食べながら歩いている';
    if (!m.lively && s == LineSense.merry) return '$moodなのに楽しそうなことば';
    if (!m.playful && running) return '$moodなのに走っている';
    if (mood == PetMood.stuffed && s == LineSense.hungry) return '満腹なのに食べたがる';
    if (mood != PetMood.stuffed && s == LineSense.full) return '満腹でないのに満腹のことば';
    if (mood == PetMood.hungry && s == LineSense.full) return '空腹なのに満腹のことば';
    return null;
  }

  /// 機嫌と顔の矛盾（なければ null）。[face]：歩き・座りの絵は、もとの顔にもどして渡す
  static String? faceConflict(PetMood mood, PetExpression face) {
    final warm = MoodManner.of(mood).warm;
    if (!warm && FaceWhims.isMerry(face)) return '$moodなのに笑っている';
    if (warm && (face == PetExpression.sulky || face == PetExpression.angry)) {
      return '$moodなのに怒っている';
    }
    return null;
  }

  /// 出したい顔の絵がなく、ふつうの顔で代わりに出しているか
  static bool missingArt(PetExpression want, PetExpression shown) =>
      want != PetExpression.normal && shown == PetExpression.normal;

  /// 状態のことばが、全部そろっているか
  static Iterable<PetMood> get talkative =>
      PetMood.values.where((m) => PetLines.forMood(m) != null);
}
