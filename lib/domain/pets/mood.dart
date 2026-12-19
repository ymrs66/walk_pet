import 'appetite.dart';
import 'growth.dart';
import 'personality.dart';
import 'pet_assets.dart';
import 'satiety.dart';
import 'sleep.dart';

/// いまの機嫌（Phase 4m・暫定）。保存しない：満腹度・なかよし度・性格・直前のふれあいから、
/// そのたびに決める。**機嫌で損をすることはない**（表情とセリフだけ）
enum PetMood {
  great('とってもごきげん', '🥰'),
  good('ごきげん', '😊'),
  normal('ふつう', '🙂'),
  grumpy('ちょっと不機嫌', '😕'),
  hungry('おなかぺこぺこ', '🥺'),
  asleep('おやすみ中', '💤'),
  sleepy('ねむそう', '🥱'),
  waking('ねおき', '🥱'),
  crabby('ねおきで ふきげん', '😾'),
  stuffed('おなかいっぱい', '😮‍💨'),
  sulking('すねている', '💢'),
  egg('たまごの中', '🥚');

  const PetMood(this.label, this.emoji);
  final String label;
  final String emoji;

  /// ふだんの表情（なでた・食べた・進化などの一時的な表情のほうが優先）。
  /// 絵がない表情は、近い表情か normal で代わりに出る（[PetExpression.fallbacks]）
  PetExpression get expression => switch (this) {
    // 笑顔を出しっぱなしにしない：ふだんは、おだやかな微笑み。喜び・大喜びは、ときどき（[FaceWhims]）
    great || stuffed => PetExpression.smile,
    hungry => PetExpression.hungry,
    // 怒り顔は、すねている間にときどき（[FaceWhims]）
    sulking || crabby || grumpy => PetExpression.sulky,
    asleep => PetExpression.sleep,
    sleepy || waking => PetExpression.sleepy,
    good || normal || egg => PetExpression.normal,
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

  /// 上から順に：たまご → すねている → ねている・寝起き → 満腹でしばらく食べない →
  /// おなかぺこぺこ → ねむそう → 点数。
  ///
  /// 点数：満腹度（70 以上 2・40 以上 1）＋ なかよし（ハート 3 つ以上 1）＋
  /// きょうのふれあい・食べたばかり 1 ＋ 性格（人なつっこい子は +1、あまえんぼは
  /// きょうまだなでてもらっていないと −1）
  static PetMood of(
    PetGrowth pet,
    DateTime now, {
    PetRest rest = PetRest.awake,
    Personality? personality,
  }) {
    if (pet.stage == GrowthStage.egg) return PetMood.egg;
    final p = personality ?? Personalities.of(pet.speciesId);
    if (sulking(pet, now, personality: p)) return PetMood.sulking;
    final fed = pet.lastFedAt;
    final justFed =
        fed != null && !now.isBefore(fed) && now.difference(fed) <= fedHappy;
    switch (rest) {
      case PetRest.sleeping:
        return PetMood.asleep;
      case PetRest.waking:
        return PetMood.waking;
      case PetRest.grumpy:
        return PetMood.crabby;
      case PetRest.awake || PetRest.sleepy:
        break;
    }
    if (Appetite.resting(pet, now)) return PetMood.stuffed;
    final satiety = Satiety.now(pet, now);
    if (satiety <= Satiety.hungryAt) return PetMood.hungry;
    if (rest == PetRest.sleepy) return PetMood.sleepy;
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
