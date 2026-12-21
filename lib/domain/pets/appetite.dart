import 'package:flutter/foundation.dart';

import 'growth.dart';
import 'personality.dart';
import 'pet_assets.dart';
import 'satiety.dart';

/// おなかいっぱいのときの食べかた（Phase 4o・暫定）。**数値とセリフはここだけ**。
///
/// - 満腹度が [AppetiteHabit.refuseFrom] 以上だと、[AppetiteHabit.extra] 回だけおまけで食べて、
///   そのあとは断る。断ったときは食材を使わず、なかよし度・満腹度も変わらない
/// - 一度断ると、30 分（[Appetite.restFor]）たつか、満腹度が 90 以下に下がるまで食べない。
///   待つ時間は**最初に断ったとき**から数える（何度あげようとしても延びない）
/// - 保存するのは「満腹のときに出された回数」と「その時刻」だけ（`pets.full_tries`・`full_at`）
/// - 対象は、ふつうの食材と島の「たべもの」だけ。変身の木の実・どうぐ・おくりものは断らない
/// - なかよし度は下がらない
@immutable
class AppetiteHabit {
  const AppetiteHabit({this.refuseFrom = 100, this.extra = 1});

  final int refuseFrom;

  /// [refuseFrom] 以上でも食べる回数
  final int extra;
}

/// ごはんを出した結果
enum FeedStatus {
  /// 食べた
  fed,

  /// おなかいっぱいで断った（食材は減らない）
  refused,

  /// 持っていない・食べられない
  unavailable,
}

@immutable
class FeedResult {
  const FeedResult(
    this.status, {
    this.step = 0,
    this.line = '',
    this.growth = 0,
    this.evolved = false,
  });
  static const fed = FeedResult(FeedStatus.fed);
  static const unavailable = FeedResult(FeedStatus.unavailable);

  final FeedStatus status;

  /// 断った回数（0 から。[Appetite.lastStep] で止まる）
  final int step;

  /// 断ったときのひとこと
  final String line;

  /// ごはんで入った育成エネルギー（Ver.2.1。0 なら育たなかった）
  final int growth;

  /// ごはんで段階が進んだ（演出は今までの進化の演出を使う）
  final bool evolved;

  bool get ok => status == FeedStatus.fed;
  bool get refused => status == FeedStatus.refused;
}

class Appetite {
  static const bySpecies = <String, AppetiteHabit>{
    'sanpodori': AppetiteHabit(extra: 2), // 食いしん坊
    'ashipo': AppetiteHabit(extra: 0), // 喜んで食べるが、満腹なら断る
    'arukinoko': AppetiteHabit(refuseFrom: 93, extra: 0), // 早めに断る
    'koromichi': AppetiteHabit(extra: 0),
    'yomichiboshi': AppetiteHabit(refuseFrom: 95, extra: 0),
    'chizurin': AppetiteHabit(refuseFrom: 95, extra: 0), // きちょうめん
    'dwarf': AppetiteHabit(extra: 2),
  };
  static AppetiteHabit of(String speciesId) =>
      bySpecies[speciesId] ?? const AppetiteHabit();

  /// 断ったあと、また食べるまでの時間・満腹度
  static const restFor = Duration(minutes: 30);
  static const restUntil = 90;
  static const lastStep = 2;

  static const guide = 'おなかいっぱいなので、もう少し 時間をおいてね';

  static const _full = ['もう おなかいっぱいだよ〜', 'もう たべられないよぉ……'];

  /// 口数の少ない性格の言いかた
  static const _fullBy = <Personality, List<String>>{
    Personality.wary: ['……もう、いらない', '……おなか、いっぱい'],
    Personality.cool: ['……もう じゅうぶん', '……これいじょうは むり'],
  };

  /// くり返し出されたとき：性格によって、困る・怒る
  static const _insist = <Personality, (PetExpression, String)>{
    Personality.friendly: (PetExpression.troubled, 'うぅ〜、おなか ぱんぱんだよ〜'),
    Personality.clingy: (PetExpression.troubled, 'きもちは うれしいけど……もう はいらないの'),
    Personality.easygoing: (PetExpression.angry, 'もう〜！ たべないって いったのに〜'),
    Personality.shy: (PetExpression.troubled, '……（ふるふる。くびを よこに ふっている）'),
    Personality.wary: (PetExpression.angry, '……いらないって いった'),
    Personality.cool: (PetExpression.angry, '……しつこい'),
    Personality.fickle: (PetExpression.angry, 'ぷいっ！ もう たべないもん'),
  };

  static PetExpression expressionOf(Personality p, int step) =>
      step < lastStep ? PetExpression.satisfied : _insist[p]!.$1;

  static String lineOf(Personality p, int step) =>
      step < lastStep ? (_fullBy[p] ?? _full)[step] : _insist[p]!.$2;

  /// この子は満腹度を数えているか（たまご・島で自由に暮らす子・旧データは対象外）
  static bool _counts(PetGrowth pet) =>
      pet.satiety != null && pet.stage != GrowthStage.egg && !pet.isFree;

  /// いま効いている「満腹のときに出された回数」。
  /// 時間がたった・おなかがすいた・端末の時刻が戻った → 0（ずっと断り続けない）
  static int tries(PetGrowth pet, DateTime now) {
    final at = pet.fullAt;
    if (at == null || !_counts(pet)) return 0;
    final e = now.difference(at);
    if (e.isNegative || e >= restFor) return 0;
    return Satiety.now(pet, now) <= restUntil ? 0 : pet.fullTries;
  }

  /// もう断っていて、しばらく食べない
  static bool resting(PetGrowth pet, DateTime now) =>
      tries(pet, now) > of(pet.speciesId).extra;

  /// また食べるまでの時間（[resting] でなければ null）
  static Duration? left(PetGrowth pet, DateTime now) =>
      resting(pet, now) ? restFor - now.difference(pet.fullAt!) : null;

  static bool _full100(PetGrowth pet, DateTime now) =>
      Satiety.now(pet, now) >= of(pet.speciesId).refuseFrom;

  /// いまごはんを出すと断るか
  static bool refuses(PetGrowth pet, DateTime now) =>
      _counts(pet) &&
      (resting(pet, now) ||
          _full100(pet, now) && tries(pet, now) >= of(pet.speciesId).extra);

  /// ごはんを出したときの答えと、保存する回数・時刻（null は保存なし）
  static ({FeedResult result, ({int tries, DateTime at})? save}) offer(
    PetGrowth pet,
    DateTime now, {
    Personality? personality,
  }) {
    final n = tries(pet, now);
    if (!refuses(pet, now)) {
      return (
        result: FeedResult.fed,
        save: _counts(pet) && _full100(pet, now)
            ? (tries: n + 1, at: now)
            : null,
      );
    }
    final extra = of(pet.speciesId).extra;
    final step = (n - extra).clamp(0, lastStep);
    return (
      result: FeedResult(
        FeedStatus.refused,
        step: step,
        line: lineOf(personality ?? Personalities.of(pet.speciesId), step),
      ),
      save: (
        tries: extra + step + 1,
        // 最初に断ったときだけ時刻を残す（待つ時間を延ばさない）
        at: n > extra ? pet.fullAt! : now,
      ),
    );
  }

  /// 食べたときの、満腹度のひとこと（好みの反応に**足す**。ふつうのときは null）
  static String? note({required int before, required int after}) {
    if (before < 30) return 'ぺこぺこだったの。ありがとう！';
    if (before >= Satiety.max) return '……ちょっと たべすぎたかも';
    if (after >= Satiety.max) return 'おなか いっぱい！';
    if (after >= Satiety.fullFrom) return 'もうすぐ おなかいっぱい〜';
    if (after >= 70) return 'まんぞく〜';
    return null;
  }
}
