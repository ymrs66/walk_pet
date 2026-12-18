import '../island/island.dart';
import 'pet_assets.dart';

/// プレゼント（島の素材の「おくりもの」）の好み（Phase 6-3b・暫定）。
///
/// - 種族ごとの 4 段階。**どれでもなかよし度は増える**（減ることはない）
/// - 今までの「素材ごとの効果量」と「好きなエリアの物は 2 倍」は使わない。
///   好きなエリアの物は、表の好みに入れてある（二重に効かせない）
/// - 個体ごとのランダムな好み・気分による変化はない（将来の案）
enum GiftTaste {
  love('大好き', 6, '💖'),
  like('好き', 4, '💗'),
  normal('ふつう', 2, '🙂'),
  meh('いまひとつ', 1, '💧');

  const GiftTaste(this.label, this.gain, this.mark);
  final String label;

  /// 上がるなかよし度
  final int gain;
  final String mark;

  /// もらったときの表情（絵がなければ近い表情で代わりに出る）
  PetExpression get expression => switch (this) {
    love => PetExpression.delighted,
    like => PetExpression.happy,
    normal => PetExpression.normal,
    meh => PetExpression.troubled,
  };
}

class GiftTastes {
  /// めずらしい素材は、どの好みでもこれだけ多く上がる
  static const rareBonus = 2;

  /// 種族 → 素材 → 好み。書いていない素材は「ふつう」。
  /// 表のない種族は、好きなエリアの物だけ「好き」（[of]）
  static const Map<String, Map<String, GiftTaste>> table = {
    // さんぽどり：ふわふわの羽は なかまのにおい。かたい貝は つつけない
    'sanpodori': {
      'hane': GiftTaste.love,
      'clover4': GiftTaste.like,
      'kisetsu': GiftTaste.like,
      'hotaru': GiftTaste.like,
      'kai': GiftTaste.meh,
      'kaigara': GiftTaste.meh,
    },
    // あしぽ：さみしがりなので、手紙がいちばん。葉っぱは あしあとを かくしてしまう
    'ashipo': {
      'tegami': GiftTaste.love,
      'clover4': GiftTaste.love,
      'hane': GiftTaste.like,
      'kaigara': GiftTaste.like,
      'happa': GiftTaste.meh,
    },
    // あるきのこ：森の葉っぱが いちばん落ちつく。海の塩っぽい貝は にがて
    'arukinoko': {
      'happa': GiftTaste.love,
      'kisetsu': GiftTaste.like,
      'hotaru': GiftTaste.like,
      'clover4': GiftTaste.like,
      'kaigara': GiftTaste.meh,
      'tegami': GiftTaste.meh,
    },
  };

  static GiftTaste of(String speciesId, String materialId) {
    final own = table[speciesId];
    if (own != null) return own[materialId] ?? GiftTaste.normal;
    final home = IslandCatalog.abilities[speciesId]?.favoriteArea;
    return home != null &&
            IslandCatalog.area(home).materials.contains(materialId)
        ? GiftTaste.like
        : GiftTaste.normal;
  }

  /// 上がるなかよし度
  static int gain(String speciesId, IslandMaterial m) =>
      of(speciesId, m.id).gain + (m.rare ? rareBonus : 0);

  /// おくって判明した好みの記録のキー（図鑑の発見の記録 `discoveries` に入れる。種族ごと）
  static String key(String speciesId, String materialId) =>
      'gift:$speciesId:$materialId';

  static bool known(
    Set<String> discoveries,
    String speciesId,
    String materialId,
  ) => discoveries.contains(key(speciesId, materialId));

  /// もらったときのひとこと（{item} は素材の名前）
  static const _lines = <String, Map<GiftTaste, String>>{
    'sanpodori': {
      GiftTaste.love: 'わあっ、{item}！ これ、いちばん すきなの！',
      GiftTaste.like: '{item}だ！ ありがとう、うれしいな！',
      GiftTaste.normal: '{item}、くれるの？ ありがとう！',
      GiftTaste.meh: '{item}…？ つついても へんじがないね。でも ありがとう！',
    },
    'ashipo': {
      GiftTaste.love: '{item}！ ずっと だいじにするね、だいすき！',
      GiftTaste.like: 'えへへ、{item}。きみから もらうと うれしいな',
      GiftTaste.normal: '{item}、ありがとう。となりに おいておくね',
      GiftTaste.meh: '{item}かあ……。でも、くれた きもちが うれしいよ',
    },
    'arukinoko': {
      GiftTaste.love: '……{item}〜！ 森の いちばん いいにおい〜',
      GiftTaste.like: '……{item}、いいね〜。ありがと〜',
      GiftTaste.normal: '……{item}だ〜。もらっておくね〜',
      GiftTaste.meh: '……{item}、ちょっと ふしぎな かんじ〜。ありがと〜',
    },
  };
  static const _common = <GiftTaste, String>{
    GiftTaste.love: '{item}！ これ、だいすき！',
    GiftTaste.like: '{item}、うれしいな！',
    GiftTaste.normal: '{item}、ありがとう！',
    GiftTaste.meh: '{item}…？ でも、ありがとう！',
  };

  static String line(String speciesId, GiftTaste t, String item) =>
      (_lines[speciesId]?[t] ?? _common[t]!).replaceAll('{item}', item);
}
