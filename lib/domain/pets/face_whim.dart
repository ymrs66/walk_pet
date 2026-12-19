import 'dart:math';

import 'home_life.dart';
import 'idle_talk.dart';
import 'mood.dart';
import 'personality.dart';
import 'pet_assets.dart';
import 'scene.dart';

/// 何もしていないときに、ふと見せる表情（Phase 6-8。報告書129・130）
enum FaceWhim {
  /// そのまま（いちばん多い）
  stay(null),

  /// にこにこ
  smile(PetExpression.smile),

  /// 喜び
  happy(PetExpression.happy),

  /// 大喜び
  delighted(PetExpression.delighted),

  /// 眠そう
  sleepy(PetExpression.sleepy),

  /// 心配・戸惑い
  worried(PetExpression.troubled),

  /// 不満・すねる
  sulky(PetExpression.sulky),

  /// 怒り
  angry(PetExpression.angry);

  const FaceWhim(this.face);
  final PetExpression? face;

  bool get merry => this == smile || this == happy || this == delighted;
  bool get cross => this == sulky || this == angry;
}

/// 自発的な表情の選び方。**基本の重みに、機嫌・仲良し度・性格・時間帯の表を足し引きするだけ**
/// （条件の組み合わせは書かない。0 以下は出さない）。
///
/// - 表情だけ。保存しない・なかよし度や満腹度を変えない・セリフはふやさない
/// - 仲良し度が低い：心配・戸惑いがふえ、笑顔がへる。**怒り・不満は、機嫌の表だけ**が出す
/// - 元気のない機嫌（空腹・不機嫌・すねている）では笑わない。機嫌がなおったら、笑って元にもどる
class FaceWhims {
  // ---- 間隔・長さ（暫定。調整はここだけ） ----
  static const gapMin = Duration(seconds: 12);
  static const gapMax = Duration(seconds: 30);
  static const holdMin = Duration(seconds: 3);
  static const holdMax = Duration(seconds: 6);

  /// 「そのまま」が続くのは、ここまで（偶然、何分も変わらないのを防ぐ）
  static const maxStays = 4;

  // ---- 重み（暫定。調整はここだけ） ----
  static const _base = {
    FaceWhim.stay: 10,
    FaceWhim.smile: 3,
    FaceWhim.happy: 1,
    FaceWhim.sleepy: 1,
  };

  static const _mood = <PetMood, Map<FaceWhim, int>>{
    PetMood.normal: {},
    PetMood.good: {FaceWhim.smile: 3, FaceWhim.happy: 1},
    // ふだんの顔が微笑みの機嫌（微笑みの重みの 1/3 は、喜びに変わる）
    PetMood.great: {FaceWhim.happy: 2, FaceWhim.delighted: 2},
    PetMood.stuffed: {FaceWhim.happy: -2, FaceWhim.sleepy: 4},
  };

  /// 元気のない機嫌。ふだんの顔（困り顔・不満顔）は機嫌が決め、ここでは変化だけを足す
  static const _low = <PetMood, Map<FaceWhim, int>>{
    PetMood.hungry: {FaceWhim.stay: 10, FaceWhim.sulky: 2},
    PetMood.grumpy: {FaceWhim.stay: 10, FaceWhim.worried: 3},
    PetMood.crabby: {
      FaceWhim.stay: 10,
      FaceWhim.sleepy: 3,
      FaceWhim.worried: 1,
    },
    PetMood.sulking: {
      FaceWhim.stay: 10,
      FaceWhim.worried: 2,
      FaceWhim.angry: 1,
    },
  };

  /// 怒る性格の子（[PersonalityProfile.angerMargin] がある）は、不機嫌なとき怒り顔がふえる
  static const _temper = {
    PetMood.grumpy: 1,
    PetMood.crabby: 2,
    PetMood.sulking: 3,
  };

  static const _closeness = <Closeness, Map<FaceWhim, int>>{
    Closeness.stranger: {
      FaceWhim.smile: -2,
      FaceWhim.happy: -1,
      FaceWhim.worried: 3,
    },
    Closeness.warming: {FaceWhim.worried: 1},
    Closeness.friend: {FaceWhim.smile: 2, FaceWhim.happy: 1},
    Closeness.bestFriend: {
      FaceWhim.smile: 4,
      FaceWhim.happy: 2,
      FaceWhim.delighted: 1,
    },
  };

  static const _personality = <Personality, Map<FaceWhim, int>>{
    Personality.friendly: {FaceWhim.smile: 2},
    Personality.clingy: {FaceWhim.smile: 2, FaceWhim.happy: 1},
    Personality.easygoing: {
      FaceWhim.stay: 1,
      FaceWhim.smile: 1,
      FaceWhim.sleepy: 2,
    },
    Personality.shy: {FaceWhim.happy: -1, FaceWhim.worried: 1},
    Personality.wary: {FaceWhim.smile: -1, FaceWhim.worried: 1},
    Personality.cool: {FaceWhim.stay: 3, FaceWhim.happy: -1},
    Personality.fickle: {FaceWhim.stay: -2, FaceWhim.happy: 1},
  };

  static const _time = <IdleTime, Map<FaceWhim, int>>{
    IdleTime.morning: {FaceWhim.sleepy: 1},
    IdleTime.evening: {FaceWhim.smile: 1},
    IdleTime.night: {
      FaceWhim.sleepy: 3,
      FaceWhim.happy: -1,
      FaceWhim.delighted: -9,
    },
  };

  /// この状況の重み（1 以上のものだけ）。寝ている・眠い・たまごは空（何もしない）
  static Map<FaceWhim, int> weights({
    required PetMood mood,
    required Personality personality,
    required Closeness closeness,
    required IdleTime time,
  }) {
    final low = _low[mood];
    final happy = _mood[mood];
    final w = <FaceWhim, int>{};
    void add(Map<FaceWhim, int>? m) =>
        m?.forEach((k, v) => w[k] = (w[k] ?? 0) + v);
    if (low != null) {
      add(low);
      if (Personalities.profile(personality).angerMargin != null) {
        add({FaceWhim.angry: _temper[mood] ?? 0});
      }
    } else if (happy != null) {
      [
        _base,
        happy,
        _closeness[closeness],
        _personality[personality],
        _time[time],
      ].forEach(add);
      // 満腹：大はしゃぎはしない
      if (!MoodManner.of(mood).playful) w.remove(FaceWhim.delighted);
      // ふだんから微笑んでいる（とてもごきげん・満腹）：同じ微笑みのかわりに、ときどき喜ぶ。
      // 仲良し度・性格・時間帯で微笑みやすい子ほど、喜びもふえる
      if (isMerry(mood.expression)) {
        final smile = w.remove(FaceWhim.smile) ?? 0;
        add({FaceWhim.happy: max(0, smile) ~/ 3});
      }
    }
    w.removeWhere((_, v) => v <= 0);
    return w;
  }

  static bool isMerry(PetExpression x) => const {
    PetExpression.smile,
    PetExpression.happy,
    PetExpression.satisfied,
    PetExpression.delighted,
  }.contains(x);

  /// つぎの表情。[last]：前に出した顔（にこにこ以外は、続けて出さない）。
  /// [stays]：「そのまま」が続いた回数
  static FaceWhim pick(
    Random r, {
    required PetMood mood,
    required Personality personality,
    required Closeness closeness,
    required IdleTime time,
    FaceWhim? last,
    int stays = 0,
  }) {
    final w = weights(
      mood: mood,
      personality: personality,
      closeness: closeness,
      time: time,
    );
    if (stays >= maxStays && w.length > 1) w.remove(FaceWhim.stay);
    if (last != FaceWhim.smile && last != FaceWhim.stay && w.length > 1) {
      w.remove(last);
    }
    return w.isEmpty ? FaceWhim.stay : HomeLife.weighted(r, w);
  }

  /// 機嫌がなおったか（元気のない状態 → 笑ってよい状態）。すぐに、にこっとする
  static bool recovered(PetMood before, PetMood now) =>
      _low.containsKey(before) && _mood.containsKey(now);

  /// 機嫌がなおったときの顔（ふだんから微笑んでいるなら、喜ぶ）
  static FaceWhim relief(PetMood now) =>
      isMerry(now.expression) ? FaceWhim.happy : FaceWhim.smile;

  /// そばへ来たときの顔（仲良し以上）
  static FaceWhim? onArrive(PetMood mood, Closeness c) =>
      // 元気のないとき・眠いときは、笑わない
      !_mood.containsKey(mood) || c.index < Closeness.friend.index
      ? null
      : c == Closeness.bestFriend
      ? FaceWhim.happy
      : FaceWhim.smile;
}
