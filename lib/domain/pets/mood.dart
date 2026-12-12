import 'growth.dart';
import 'personality.dart';
import 'pet_assets.dart';
import 'satiety.dart';

/// いまの機嫌（Phase 4m・暫定）。保存しない：満腹度・なかよし度・性格・直前のふれあいから、
/// そのたびに決める。**機嫌で損をすることはない**（表情とセリフだけ）
enum PetMood {
  great('とってもごきげん', '🥰'),
  good('ごきげん', '😊'),
  normal('ふつう', '🙂'),
  grumpy('ちょっと不機嫌', '😕'),
  hungry('おなかぺこぺこ', '🥺'),
  asleep('おやすみ中', '💤'),
  sulking('すねている', '💢'),
  egg('たまごの中', '🥚');

  const PetMood(this.label, this.emoji);
  final String label;
  final String emoji;

  /// ふだんの表情（なでた・食べた・進化などの一時的な表情のほうが優先）。
  /// おやすみ中は、ねむりの絵がなければ normal（困った顔で寝かせない）
  PetExpression get expression => switch (this) {
    great => PetExpression.happy,
    grumpy => PetExpression.troubled,
    hungry => PetExpression.hungry,
    sulking => PetExpression.angry,
    good || normal || asleep || egg => PetExpression.normal,
  };
}

class MoodRules {
  /// 食べてからこの時間は「ごきげん」になりやすい（EmotionService と同じ 1 時間）
  static const fedHappy = Duration(hours: 1);

  /// すねているか：なですぎて困っている・怒っていて、まだ時間がたっていない
  static bool sulking(PetGrowth pet, DateTime now, {Personality? personality}) {
    final at = DateTime.tryParse(pet.patAt ?? '');
    if (at == null || now.difference(at) >= PatRules.calmAfter) return false;
    if (now.isBefore(at)) return false;
    final p = personality ?? Personalities.of(pet.speciesId);
    return pet.patStreak >
        PatRules.tolerance(p, Closeness.of(pet.affinity)) +
            Personalities.profile(p).reluctantSteps;
  }

  /// 上から順に：たまご → すねている → ねている → おなかぺこぺこ → 点数。
  ///
  /// 点数：満腹度（70 以上 2・40 以上 1）＋ なかよし（ハート 3 つ以上 1）＋
  /// きょうのふれあい・食べたばかり 1 ＋ 性格（人なつっこい子は +1、あまえんぼは
  /// きょうまだなでてもらっていないと −1）
  static PetMood of(
    PetGrowth pet,
    DateTime now, {
    required bool night,
    Personality? personality,
  }) {
    if (pet.stage == GrowthStage.egg) return PetMood.egg;
    final p = personality ?? Personalities.of(pet.speciesId);
    if (sulking(pet, now, personality: p)) return PetMood.sulking;
    final fed = pet.lastFedAt;
    final justFed =
        fed != null && !now.isBefore(fed) && now.difference(fed) <= fedHappy;
    // 夜はねている（食べたばかりのときだけ起きている。これまでと同じ）
    if (night && !justFed) return PetMood.asleep;
    final satiety = Satiety.now(pet, now);
    if (satiety <= Satiety.hungryAt) return PetMood.hungry;
    var score = satiety >= 70
        ? 2
        : satiety >= 40
        ? 1
        : 0;
    if (pet.hearts >= 3) score++;
    if (pet.touchesToday > 0 || justFed) score++;
    if (p == Personality.friendly) score++;
    if (p == Personality.clingy && pet.touchesToday == 0) score--;
    return switch (score) {
      >= 4 => PetMood.great,
      2 || 3 => PetMood.good,
      1 => PetMood.normal,
      _ => PetMood.grumpy,
    };
  }
}
