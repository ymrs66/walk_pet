import '../pets/gift_taste.dart';
import '../pets/satiety.dart';
import 'island.dart';

/// 島の素材の使い道の説明（Phase 6-3b）。図鑑・もちもので同じ文を使う。
/// **いま動いている効果だけ**を書く（これから足す使い道は、ここには書かない）。数値は決まりから読む
class MaterialGuide {
  static IslandArea areaOf(IslandMaterial m) =>
      IslandCatalog.areas.firstWhere((a) => a.materials.contains(m.id));

  static String rarity(IslandMaterial m) => m.rare ? '★ めずらしい' : 'ふつう';

  /// 使い道
  static String usage(IslandMaterial m) => switch (m.use) {
    MaterialUse.food => 'パートナーと いっしょに食べる',
    MaterialUse.gift => 'パートナーや 島の仲間に プレゼントする',
    MaterialUse.collection => '集めてながめる、記念のコレクション（なくなりません）',
  };

  /// 使ったときの効果（なければ null）
  static String? effect(IslandMaterial m) {
    switch (m.use) {
      case MaterialUse.food:
        return 'なかよし度 +${m.value}・満腹度 +${Satiety.islandGain(m.use)}';
      case MaterialUse.gift:
        final b = m.rare ? GiftTastes.rareBonus : 0;
        return 'なかよし度 +${GiftTaste.meh.gain + b}〜${GiftTaste.love.gain + b}'
            '（相手の好みで かわります）';
      case MaterialUse.collection:
        return null;
    }
  }

  /// 手に入れ方
  static String source(IslandMaterial m) =>
      '「${areaOf(m).name}」の探索で 見つかる${m.rare ? '（たまに）' : ''}';

  /// 使える画面
  static String place(IslandMaterial m) => switch (m.use) {
    MaterialUse.food => 'もちもの → 島の素材',
    MaterialUse.gift => 'もちもの → 島の素材\nしま → 仲間をタップ',
    MaterialUse.collection => 'もちもの → 島の素材（見るだけ）',
  };

  /// もちものの一覧の、短い用途
  static String short(IslandMaterial m) => switch (m.use) {
    MaterialUse.food => '食べる：なかよし +${m.value}・満腹度も 少し回復',
    MaterialUse.gift => 'おくる：なかよし度アップ（相手の好みで かわる）',
    MaterialUse.collection => 'コレクション：集めて ながめる',
  };
}
