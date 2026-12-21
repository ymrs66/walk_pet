import 'growth.dart';

/// なかま管理（Phase 4n）：育成枠と、島で自由に暮らす仲間。
///
/// ■ ことば
/// - 育成中のなかま：パートナーと、島にいる「住人」（パートナーに戻せる・育成枠に入る）
/// - 自由に暮らす仲間：島へ送り出した子（[PetGrowth.isFree]）。育成枠に入らない。
///   パートナーにできず、おなかもすかない。おしゃべり・なでる・おくりもの・探索はできる。
///   データは消さない（`pets.free_since` に時刻を入れるだけ）ので、いつでも同じ子をお迎えできる
class PetCare {
  /// 育成枠（パートナー・たまごも含む）。**数はここだけ**で変える
  static const maxRaising = 5;

  static int raising(Iterable<PetGrowth> pets) =>
      pets.where((p) => !p.isFree).length;

  static int free(Iterable<PetGrowth> pets) =>
      pets.where((p) => p.isFree).length;

  /// 枠に空きがあるか。前から枠より多い人はそのまま（減らさない）。新しいお迎えだけ待つ
  static bool hasRoom(int raising) => raising < maxRaising;

  /// 島へ送り出せるか（送り出せれば null）
  static PetCareBlock? sendBlock(PetGrowth pet, int raising) {
    if (pet.isFree) return PetCareBlock.already;
    if (!pet.grownUp) return PetCareBlock.notGrown;
    if (pet.isPartner) return PetCareBlock.partner;
    if (raising <= 1) return PetCareBlock.lastOne;
    return null;
  }

  /// 育成中のなかまに戻せるか（戻せれば null）
  static PetCareBlock? welcomeBlock(PetGrowth pet, int raising) {
    if (!pet.isFree) return PetCareBlock.already;
    if (!hasRoom(raising)) return PetCareBlock.full;
    return null;
  }
}

/// 送り出し・お迎えができない理由
enum PetCareBlock {
  notFound('いまは できません'),
  already('もう すんでいます'),
  notGrown('おとなになったら、島で暮らしてもらえるようになります'),
  partner('おさんぽ相棒は 送り出せません。別の子と おさんぽするように 替えると、島で暮らしてもらえます'),
  lastOne('さいごの1匹は 送り出せません'),
  full('育成枠が いっぱいです。だれかに 島で暮らしてもらうと、お迎えできます');

  const PetCareBlock(this.message);
  final String message;
}
