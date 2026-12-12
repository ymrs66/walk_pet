import 'dart:math';

import 'package:flutter/foundation.dart';

import 'growth.dart';
import 'personality.dart';

/// ペットの睡眠・寝起き（Phase 4o・暫定）。**数値とセリフはここだけ**。
///
/// ■ しくみ
/// - 保存するのは 2 つの時刻だけ：`woke_at`（なでて起こした時刻）・`awake_at`（起きて相手をした時刻）。
///   いまの状態は、見るたびに時刻から計算する（[SleepRules.of]）。専用のタイマー・乱数は使わない
/// - 眠るかどうかは、ペットの ID と日付（おひるねは 1 時間ごと）で決まる。
///   同じ時間なら、画面を行き来しても・再起動しても同じ答えになる
/// - 起こした・ごはんをあげたあとは、夜でも [SleepRules.stayAwake] のあいだ起きている
/// - 睡眠で損をすることはない（成長・なかよし度・歩数の報酬は変えない。操作も止めない）
enum PetRest {
  awake('起きている'),
  sleepy('眠そう'),
  sleeping('睡眠中'),
  waking('寝起き'),
  grumpy('起こされて不機嫌');

  const PetRest(this.label);

  /// 開発メニュー用（画面の表示は `PetMood.label`）
  final String label;
}

/// 種族ごとの眠りかた（時刻は 0〜24。[to] が [from] 以下なら翌朝まで）
@immutable
class SleepHabit {
  const SleepHabit({
    this.from = 22,
    this.to = 6,
    this.chance = 95,
    this.jitter = 30,
    this.napFrom = 13,
    this.napTo = 16,
    this.napChance = 8,
    this.extraTaps = 0,
  });

  /// おもに眠る時間帯
  final double from;
  final double to;

  /// その日に眠る割合（%）。はずれた日は夜ふかし
  final int chance;

  /// 眠る時刻の、日ごとのばらつき（± 分）
  final int jitter;

  /// おひるねする時間帯と、1 時間ごとの割合（%）
  final int napFrom;
  final int napTo;
  final int napChance;

  /// 起きるまでになでる回数を、性格の回数に足す（よく眠る子）
  final int extraTaps;

  /// 夜に元気な子（おもに眠るのが昼間）
  bool get nocturnal => to > from;
}

class SleepHabits {
  static const standard = SleepHabit();

  static const bySpecies = <String, SleepHabit>{
    // 夜は眠る。昼間は元気
    'sanpodori': SleepHabit(),
    // 活発だけど、ときどきおひるね
    'ashipo': SleepHabit(napFrom: 12, napTo: 17, napChance: 20),
    // マイペースで昼寝が好き
    'arukinoko': SleepHabit(
      from: 21.5,
      to: 7,
      napFrom: 12,
      napTo: 17,
      napChance: 40,
    ),
    'pokke': SleepHabit(napChance: 5),
    // ゆっくり過ごし、時々眠る
    'koromichi': SleepHabit(chance: 90, napFrom: 12, napTo: 17, napChance: 20),
    // よく眠る
    'mofuashi': SleepHabit(
      from: 21,
      to: 8,
      chance: 100,
      napFrom: 12,
      napTo: 18,
      napChance: 45,
      extraTaps: 1,
    ),
    // 夜に元気。昼間に眠る
    'yomichiboshi': SleepHabit(from: 9, to: 16, chance: 80, napChance: 0),
    // 規則的：毎日おなじ時刻に眠り、13 時台に少しだけおひるね
    'chizurin': SleepHabit(
      chance: 100,
      jitter: 0,
      napFrom: 13,
      napTo: 14,
      napChance: 100,
    ),
    // きまぐれ：夜ふかしも、とつぜんのおひるねも
    'fairy': SleepHabit(
      chance: 60,
      jitter: 60,
      napFrom: 12,
      napTo: 20,
      napChance: 25,
    ),
    'werewolf': SleepHabit(from: 10, to: 15, chance: 65, napChance: 0),
    'dwarf': SleepHabit(napChance: 10),
  };

  static SleepHabit of(String speciesId) => bySpecies[speciesId] ?? standard;
}

/// 寝ているときになでた反応（性格ごと）
@immutable
class WakeStyle {
  const WakeStyle({
    required this.wake,
    this.murmur = const ['すぅ……すぅ……', '……むにゃ……'],
    this.grumpy = const [],
    this.grumpyChance = 0,
    this.taps = 1,
  });

  /// 起きたときのひとこと
  final List<String> wake;

  /// なでても まだ寝ているとき
  final List<String> murmur;

  /// 起こされて不機嫌なとき（[grumpyChance] %）
  final List<String> grumpy;
  final int grumpyChance;

  /// 何回なでると起きるか
  final int taps;

  static const styles = <Personality, WakeStyle>{
    Personality.friendly: WakeStyle(wake: ['ふぁ〜……おはよう！', 'むにゃ……あ、きてくれたの？']),
    Personality.clingy: WakeStyle(wake: ['もうちょっと なでて〜', 'ふぁ……きみの ゆめ みてたよ〜']),
    Personality.easygoing: WakeStyle(
      wake: ['……ん〜、おはよ〜', 'ふわぁ……よく ねた〜'],
      grumpy: ['もぉ〜、まだねむいよ！', 'むぅ〜、いい ゆめ だったのに〜'],
      grumpyChance: 40,
      taps: 2,
    ),
    Personality.shy: WakeStyle(wake: ['あ……ね、ねてた……？', '……ねがお、みた？']),
    Personality.wary: WakeStyle(
      wake: ['……ん。……きみか', '……ふぁ。べつに、ねてない'],
      grumpy: ['……なんだよ、ねてたのに', '……おどかさないで'],
      grumpyChance: 50,
    ),
    Personality.cool: WakeStyle(
      wake: ['……ん、おきてる', '……ふぁ……なに？'],
      murmur: ['……むにゃ……'],
      grumpy: ['……ねむいんだけど', '……あとに して'],
      grumpyChance: 20,
      taps: 2,
    ),
    Personality.fickle: WakeStyle(
      wake: ['ふぁ〜。いい ゆめ だった！', 'おはよ〜！ ……もう いっかい ねよっかな'],
      grumpy: ['もう〜、いいところ だったのに！', 'ぷい。いま おきたく なかった〜'],
      grumpyChance: 40,
    ),
  };

  static WakeStyle of(Personality p) => styles[p]!;
}

/// 睡眠の決まり（純粋な関数）
class SleepRules {
  /// 起こした・相手をしたあと、これだけは眠らない（夜でもすぐ寝なおさない）
  static const stayAwake = Duration(hours: 1);

  /// 寝起きのぼんやり・寝起きの不機嫌が続く時間（どちらも時間で自然になおる）
  static const wakingFor = Duration(minutes: 1);
  static const grumpyFor = Duration(minutes: 5);

  /// 眠る前・起きたあとの「眠そう」（分）
  static const sleepyBefore = 30;
  static const sleepyAfter = 20;

  /// 1 回のおひるね（その時間の 0 分から）と、そのあとの「眠そう」（分）
  static const napMinutes = 40;
  static const napSleepy = 10;

  /// これ以上相手をしていなければ、おひるねしていることがふえる
  static const longAway = Duration(hours: 8);

  /// [at] からの時間。時刻が戻っている（未来の記録）・記録がないなら null
  static Duration? since(DateTime? at, DateTime now) {
    if (at == null) return null;
    final d = now.difference(at);
    return d.isNegative ? null : d;
  }

  static bool _within(DateTime? at, DateTime now, Duration d) {
    final e = since(at, now);
    return e != null && e < d;
  }

  /// 0〜99。端末・起動によらず同じ値になる（FNV-1a）
  static int roll(String key) {
    var h = 0x811c9dc5;
    for (final c in key.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return (h ^ (h >> 15)) % 100;
  }

  /// いまの状態。[clock] は時間帯を決める時刻（開発メニューの時間帯の変更用。ふだんは [now]）
  static PetRest of(
    PetGrowth pet,
    DateTime now, {
    DateTime? clock,
    Personality? personality,
  }) {
    // たまご・進化の前後は眠らせない（演出をじゃましない）
    if (pet.stage == GrowthStage.egg ||
        pet.branchPending ||
        pet.evolutionPending) {
      return PetRest.awake;
    }
    final p = personality ?? Personalities.of(pet.speciesId);
    if (_within(pet.wokeAt, now, grumpyFor) && wokeGrumpy(pet, p)) {
      return PetRest.grumpy;
    }
    if (_within(pet.wokeAt, now, wakingFor)) return PetRest.waking;
    if (_within(pet.wokeAt, now, stayAwake) ||
        _within(pet.awakeAt, now, stayAwake) ||
        _within(pet.lastFedAt, now, stayAwake)) {
      return PetRest.awake;
    }
    final alone = since(pet.awakeAt, now);
    return scheduled(
      pet.id,
      SleepHabits.of(pet.speciesId),
      clock ?? now,
      longAlone: alone == null || alone >= longAway,
    );
  }

  /// 起こされて不機嫌か（起こした時刻で決まる。見るたびに変わらない）
  static bool wokeGrumpy(PetGrowth pet, Personality p) {
    final at = pet.wokeAt;
    return at != null && rollGrumpy(pet.id, at, p);
  }

  static bool rollGrumpy(String petId, DateTime at, Personality p) =>
      roll('$petId/${at.millisecondsSinceEpoch}/grumpy') <
      WakeStyle.of(p).grumpyChance;

  static String _day(DateTime d) => '${d.year}-${d.month}-${d.day}';

  /// 時間帯だけで決めた状態（相手をした記録は見ない）
  static PetRest scheduled(
    String petId,
    SleepHabit h,
    DateTime clock, {
    bool longAlone = false,
  }) {
    final minute = clock.hour * 60 + clock.minute;
    final yesterday = DateTime(clock.year, clock.month, clock.day - 1);
    var sleepy = false;
    // きのうの夜から続いている分と、きょう始まる分
    for (final (day, offset) in [(yesterday, 1440), (clock, 0)]) {
      final key = '$petId/${_day(day)}';
      if (roll('$key/sleep') >= h.chance) continue;
      final shift = h.jitter * (roll('$key/bed') - 50) ~/ 50;
      final start = (h.from * 60).round() + shift;
      final end = (h.to * 60).round() + (h.to <= h.from ? 1440 : 0) + shift;
      final m = minute + offset;
      if (m >= start && m < end) return PetRest.sleeping;
      if (m >= start - sleepyBefore && m < end + sleepyAfter) sleepy = true;
    }
    if (clock.hour >= h.napFrom && clock.hour < h.napTo && h.napChance > 0) {
      final chance = longAlone ? min(100, h.napChance * 2) : h.napChance;
      if (roll('$petId/${_day(clock)}/nap${clock.hour}') < chance) {
        if (clock.minute < napMinutes) return PetRest.sleeping;
        if (clock.minute < napMinutes + napSleepy) sleepy = true;
      }
    }
    return sleepy ? PetRest.sleepy : PetRest.awake;
  }

  /// 寝ている子をなでた。[taps]：今回を含めた、続けてなでた回数。
  /// なかよし度は増えも減りもしない（起こしただけで損をしない・起こして得もしない）
  static PatOutcome touchSleeping({
    required String petId,
    required String speciesId,
    required Personality personality,
    required int affinity,
    required int taps,
    required DateTime now,
  }) {
    final style = WakeStyle.of(personality);
    final wakes = taps >= style.taps + SleepHabits.of(speciesId).extraTaps;
    final grumpy = wakes && rollGrumpy(petId, now, personality);
    final lines = !wakes
        ? style.murmur
        : grumpy
        ? style.grumpy
        : style.wake;
    return PatOutcome(
      reaction: !wakes
          ? PatReaction.asleep
          : grumpy
          ? PatReaction.crabby
          : PatReaction.drowsy,
      personality: personality,
      closeness: Closeness.of(affinity),
      streak: taps,
      line: lines[roll('$petId/${now.millisecondsSinceEpoch}') % lines.length],
    );
  }
}
