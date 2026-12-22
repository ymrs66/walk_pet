import 'package:flutter/foundation.dart';

import '../island/island.dart';
import '../pets/species.dart';

/// 思い出の品（Ver.2.1。報告書 178・180）：たからもの・きねんひん。
///
/// - **効果はない**（歩数・育ち・探索の成功率を変えない）。集めて、思い出を見るための物
/// - 減らない・なくならない。DB の `collectibles` に、1 種類につき 1 行
/// - 名前・絵・文・条件は、このファイルだけで変えられる（種類を足しても DB の版は上げなくてよい）。
///   **ID は変えない**（保存した記録と画像のファイル名に使う）
enum CollectKind {
  /// ゆめのすがたの子が、島の探索で見つける
  treasure,

  /// 「はじめて」の日に届く（ちいさな目標と連動）
  keepsake,
}

@immutable
class CollectItem {
  const CollectItem.treasure(
    this.id, {
    required String this.form,
    required this.name,
    required this.emoji,
    required this.description,
  }) : kind = CollectKind.treasure,
       achievement = null,
       hint = null;

  const CollectItem.keepsake(
    this.id, {
    required String this.achievement,
    required this.name,
    required this.emoji,
    required this.description,
    required String this.hint,
  }) : kind = CollectKind.keepsake,
       form = null;

  final String id;
  final CollectKind kind;

  /// たからもの：見つけられるゆめのすがた（`DreamForm` の ID）
  final String? form;

  /// きねんひん：届くきっかけの目標（`Achievements` の ID）
  final String? achievement;
  final String name;

  /// 正式画像がないときの仮の絵
  final String emoji;
  final String description;

  /// きねんひんの入手のヒント（たからものは [Collection.hintOf] が姿から作る）
  final String? hint;

  /// 小さなます目に出す名前（単語の途中で折り返さないように、空白で行を分ける）
  String get lines => name.replaceAll(' ', '\n');

  /// DB の `item_id`
  String get key => '${kind.name}:$id';

  /// 正式画像（なければ [emoji] を出す）。納品名と同じ
  String get asset =>
      '${Collection.dir}${[kind.name, ?form, id].join('__')}.webp';
}

class Collection {
  static const dir = 'assets/items_final/';

  static const treasures = <CollectItem>[
    CollectItem.treasure(
      'moon_flower',
      form: 'fairy',
      name: '月夜の花',
      emoji: '🌼',
      description: '夜にだけ ひらく、しずかな花',
    ),
    CollectItem.treasure(
      'golden_leaf',
      form: 'fairy',
      name: '黄金の葉っぱ',
      emoji: '🍂',
      description: '日ざしを ためこんだ葉っぱ',
    ),
    CollectItem.treasure(
      'fairy_vial',
      form: 'fairy',
      name: '妖精のこびん',
      emoji: '🧪',
      description: 'ふると、すずのような音がする',
    ),
    CollectItem.treasure(
      'night_stone',
      form: 'werewolf',
      name: '夜空の石',
      emoji: '🌌',
      description: '夜空を とじこめたような石',
    ),
    CollectItem.treasure(
      'legend_footprint',
      form: 'werewolf',
      name: '伝説の足あと石',
      emoji: '🐾',
      description: 'むかしの だれかの、大きな足あと',
    ),
    CollectItem.treasure(
      'rainbow_ore',
      form: 'werewolf',
      name: '虹色の鉱石',
      emoji: '🔮',
      description: '光にかざすと、色が うつりかわる',
    ),
    CollectItem.treasure(
      'old_key',
      form: 'dwarf',
      name: '古びた鍵',
      emoji: '🗝️',
      description: 'どこの扉の鍵かは、だれも知らない',
    ),
    CollectItem.treasure(
      'traveler_compass',
      form: 'dwarf',
      name: '旅人の羅針盤',
      emoji: '🧭',
      description: 'いつも、帰り道を さしてくれる',
    ),
    CollectItem.treasure(
      'secret_map',
      form: 'dwarf',
      name: '秘密の地図',
      emoji: '🗺️',
      description: 'ばつ印の場所には、なにがあるのかな',
    ),
  ];

  static const keepsakes = <CollectItem>[
    CollectItem.keepsake(
      'first_eggshell',
      achievement: 'hatch',
      name: 'はじめての たまごのから',
      emoji: '🥚',
      description: 'はじめて たまごが かえった日の 思い出',
      hint: 'はじめて たまごが かえると、届くよ',
    ),
    CollectItem.keepsake(
      'adult_ribbon',
      achievement: 'grow_adult',
      name: 'おとなの日の リボン',
      emoji: '🎀',
      description: 'りっぱに そだった日の 思い出',
      hint: 'だれかが はじめて おとなになると、届くよ',
    ),
    CollectItem.keepsake(
      'light_lantern',
      achievement: 'grow_light',
      name: 'ひかりの ランタン',
      emoji: '🏮',
      description: 'ひかりに つつまれた日の 思い出',
      hint: 'だれかが はじめて ひかりのすがたになると、届くよ',
    ),
    CollectItem.keepsake(
      'dream_bookmark',
      achievement: 'dream_form',
      name: 'ゆめの しおり',
      emoji: '🔖',
      description: 'ふしぎな ゆめを見た日の 思い出',
      hint: 'だれかが はじめて ゆめのすがたになると、届くよ',
    ),
    CollectItem.keepsake(
      'bond_bracelet',
      achievement: 'affinity_max',
      name: 'なかよしの ブレスレット',
      emoji: '📿',
      description: 'いちばんの なかよしに なった日の 思い出',
      hint: 'だれかと「最高の相棒」になると、届くよ',
    ),
    CollectItem.keepsake(
      'picnic_flask',
      achievement: 'area_forest',
      name: 'はじめての遠足の すいとう',
      emoji: '🧃',
      description: 'はじめて遠くまで 歩いた日の 思い出',
      // 場所の名前は、見つけるまで書かない（図鑑・目標と同じ）
      hint: '歩いて、島の 2つ目の場所を 見つけると、届くよ',
    ),
  ];

  static const all = [...treasures, ...keepsakes];

  /// `item_id`（知らない物なら null）
  static CollectItem? byKey(String key) {
    for (final i in all) {
      if (i.key == key) return i;
    }
    return null;
  }

  static CollectItem? treasure(String? id) =>
      id == null ? null : byKey('${CollectKind.treasure.name}:$id');

  static List<CollectItem> treasuresOf(String form) => [
    for (final i in treasures)
      if (i.form == form) i,
  ];

  static DreamForm? formOf(CollectItem i) {
    for (final f in DreamForm.all) {
      if (f.id == i.form) return f;
    }
    return null;
  }

  /// まだ手に入れていない物の、入手のヒント。
  /// [formFound]：その姿に変身したことがある（ないうちは、姿の名前を書かない）
  static String hintOf(CollectItem i, {required bool formFound}) {
    if (i.hint case final h?) return h;
    final who = formFound ? '「${formOf(i)?.name}」' : 'まだ見ぬ ゆめのすがた';
    return '$whoになった子と いっしょに歩くと、島の探索で 見つかることがあるよ。\n'
        '「？の木の実」を食べると、だれかの すがたに 変身するよ';
  }
}

/// 手に入れた思い出の品の記録（`collectibles` の 1 行）
@immutable
class CollectRecord {
  const CollectRecord({
    required this.item,
    required this.count,
    required this.source,
    required this.seen,
    this.firstDate,
    this.petId,
    this.petName,
    this.speciesId,
    this.form,
    this.areaId,
  });

  /// 島の探索で見つけた・目標を達成した・前からの達成分・機種変更で引き継いだ
  static const find = 'find';
  static const achieved = 'achievement';
  static const retro = 'retro';
  static const transfer = 'transfer';

  final CollectItem item;
  final int count;
  final String source;

  /// 発見の演出・お知らせを見た
  final bool seen;

  /// はじめて手に入れた日。分からなければ null
  final String? firstDate;
  final String? petId;

  /// そのときの名前（あとで名前を変えても、そのまま）
  final String? petName;
  final String? speciesId;
  final String? form;
  final String? areaId;

  /// 演出・まとめのお知らせを、これから出す（きねんひんは、目標達成のお知らせと一緒に知らせる）
  bool get waiting => !seen && (source == find || source == retro);
}

/// 1 回の抽選の結果
typedef DreamDraw = ({CollectItem? item, int left, int miss});

/// 「ゆめのちから」（Ver.2.1。報告書 180）：変身した子が、その姿のたからものを見つける力。
///
/// - 変身・変身しなおしで [charge] 回にもどる（足し算はしない）。ごはん・鈴で期限が延びても増えない
/// - 使うのは、島の探索で**何も見つからなかった回だけ**。素材・特別などうぐが見つかった回、
///   その日にもうたからものを見つけたあとの回では減らない。歩かない日も減らない
/// - 続けて見つからなかった回数（miss）は**ペットごと**に、変身をまたいで引き継ぐ。
///   だから、同じ子では**続けて [guarantee] 回以内に必ず**見つかる
/// - まだ 1 つも見つけていない間は、全員の合計で [firstWithin] 回以内に必ず見つかる
/// - 1 日に見つかるのは、全体で 1 つ
/// - 歩数・育ち・なかよし度・いままでの探索の結果は、何も変えない
class DreamPower {
  static const charge = 15;
  static const chance = 0.15;
  static const guarantee = 15;
  static const firstWithin = 5;

  /// まだ持っていない物から選ぶ割合
  static const newChance = 0.7;

  /// 1 回分の抽選。[left] が 0 なら何もしない（null）。
  /// [seed] が同じなら結果も同じ（保存した回は作り直さないが、途中で止まってやりなおしても変わらない）
  static DreamDraw? draw({
    required String seed,
    required String form,
    required int left,
    required int miss,
    required int missTotal,
    required bool anyFound,
    required Set<String> owned,
  }) {
    final items = Collection.treasuresOf(form);
    if (left <= 0 || items.isEmpty) return null;
    final must =
        miss + 1 >= guarantee || (!anyFound && missTotal + 1 >= firstWithin);
    final r = StableRandom('$seed#dream');
    if (!(r.next() < chance) && !must) {
      return (item: null, left: left - 1, miss: miss + 1);
    }
    final fresh = [
      for (final i in items)
        if (!owned.contains(i.key)) i,
    ];
    final from = fresh.isNotEmpty && r.next() < newChance ? fresh : items;
    return (item: from[r.nextInt(from.length)], left: left - 1, miss: 0);
  }

  /// その日の [start]〜[end]（まだ数えていなかった時間）に、変身していた時間が重なるか。
  /// [from] が null なら、始まりは分からない（しばらない）
  static bool overlaps({
    required DateTime start,
    required DateTime end,
    required DateTime? from,
    required DateTime? until,
  }) =>
      until != null &&
      !until.isBefore(start) &&
      (from == null || !from.isAfter(end));

  /// もう持っている物に出会ったときの、おみやげ。その場所のふつうの素材から、姿の得意に合う物を 1 つ
  static IslandMaterial? souvenir(String form, String areaId, String seed) {
    final normals = [
      for (final id in IslandCatalog.area(areaId).materials)
        if (!IslandCatalog.material(id).rare) id,
    ];
    if (normals.isEmpty) return null;
    final liked = [
      for (final id in normals)
        if (_likes[form]?.contains(id) ?? false) id,
    ];
    final from = liked.isEmpty ? normals : liked;
    return IslandCatalog.material(
      from[StableRandom('$seed#souvenir').nextInt(from.length)],
    );
  }

  static const _likes = <String, Set<String>>{
    // 妖精：花・葉・木の実
    'fairy': {
      'kinomi_s',
      'tane',
      'happa',
      'yakusou',
      'watage',
      'kisetsu',
      'yakousou',
    },
    // 狼男：石・かけら
    'werewolf': {'koishi', 'hoshi_kakera', 'hane', 'kai'},
    // 小人：拾いもの
    'dwarf': {'ryuboku', 'bin', 'chizu_kire', 'tegami', 'kinoko'},
  };

  /// 島のできごとに残す文。はじめての物は、受け取るまで名前を書かない
  static String story({
    required String petName,
    required String areaId,
    required CollectItem item,
    required IslandMaterial? souvenir,
  }) {
    final head = 'ゆめのすがたの $petNameは ${IslandCatalog.area(areaId).name}へ。';
    return souvenir == null
        ? '$head\nだれも気づかない 小さな光を たどったら、たからものを 見つけた！'
        : '$head\nまた「${item.name}」に 出会った！　${souvenir.name}も 1こ 持ち帰ったよ';
  }
}
