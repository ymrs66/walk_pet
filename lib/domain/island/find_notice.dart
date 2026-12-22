import '../collection/collection.dart';
import '../items/special_items.dart';
import 'island.dart';

/// 発見のお知らせの強さ（あとのものほど目立つ。Phase 6-3d）
enum NoticeLevel { normal, first, special, area }

/// アプリの中の発見のお知らせ 1 枚分。同じときに起きた発見は 1 枚にまとめる。
///
/// - 何も見つからなかった探索は、お知らせにしない（島のできごとにだけ残る）
/// - 受け取ったかどうかは変えない（お知らせを閉じても、あとで受け取れる）
class FindNotice {
  const FindNotice({
    required this.level,
    required this.title,
    required this.items,
    required this.finds,
    required this.areas,
    this.more = 0,
    this.finder,
  });

  final NoticeLevel level;
  final String title;

  /// 見つけた物（[maxItems] 種類まで。めずらしい物から。残りの数は [more]）
  final List<NoticeItem> items;
  final int more;

  /// お知らせずみの印を付ける対象
  final List<IslandFindRecord> finds;
  final List<String> areas;

  /// 見つけた子（1 匹だけのとき）
  final IslandFindRecord? finder;

  static const maxItems = 3;

  /// [areas] はまだ知らせていない新しいエリア。知らせることがなければ null。
  /// [treasures] は、もう持っているたからもの（`CollectItem.key`。Ver.2.1）
  static FindNotice? of({
    required List<IslandFindRecord> finds,
    required List<String> areas,
    required Set<String> discoveries,
    Set<String> treasures = const {},
  }) {
    final fresh = [
      for (final f in finds)
        if (!f.notified && f.claimable) f,
    ];
    if (fresh.isEmpty && areas.isEmpty) return null;
    final materials = <String, int>{};
    final gifts = <String, int>{};
    for (final f in fresh) {
      if (f.found) {
        materials[f.materialId] = (materials[f.materialId] ?? 0) + f.count;
      }
      if (f.giftItem case final g?) gifts[g] = (gifts[g] ?? 0) + 1;
    }
    final found = <String, int>{};
    for (final f in fresh) {
      if (f.treasureId case final id?) found[id] = (found[id] ?? 0) + 1;
    }
    final items = [
      // たからもの：はじめての物は、受け取ったときの楽しみに、名前を書かない
      for (final e in found.entries)
        if (Collection.treasure(e.key) case final i?)
          treasures.contains(i.key)
              ? NoticeItem(
                  icon: i.emoji,
                  name: i.name,
                  count: e.value,
                  special: true,
                )
              : NoticeItem(
                  icon: '🎁',
                  name: 'たからもの',
                  count: e.value,
                  isNew: true,
                  special: true,
                ),
      for (final e in gifts.entries)
        if (SpecialItems.byId(e.key) case final i?)
          NoticeItem(
            icon: i.emoji,
            name: i.name,
            count: e.value,
            isNew: !discoveries.contains(SpecialItems.discoveryKey(i.id)),
            special: true,
          ),
      for (final e in materials.entries)
        if (IslandCatalog.materialOrNull(e.key) case final m?)
          NoticeItem(
            icon: m.icon,
            name: m.name,
            count: e.value,
            isNew: !discoveries.contains(IslandCatalog.discoveryKey(m.id)),
            special: m.rare,
          ),
    ]..sort((a, b) => b.weight.compareTo(a.weight));
    final one = {for (final f in fresh) f.petId}.length == 1;
    final who = one ? fresh.first.petName : 'なかまたち';
    return FindNotice(
      level: areas.isNotEmpty
          ? NoticeLevel.area
          : items.any((i) => i.special)
          ? NoticeLevel.special
          : items.any((i) => i.isNew)
          ? NoticeLevel.first
          : NoticeLevel.normal,
      // エリアの名前は、霧が晴れる演出まで言わない
      title: areas.isNotEmpty
          ? '霧が晴れて、新しい場所が 見えてきたよ！'
          : items.length == 1
          ? '$whoが ${items.single.name}を 見つけたよ！'
          : '$whoが いろいろ 見つけてきたよ！',
      items: items.take(maxItems).toList(),
      more: items.length > maxItems ? items.length - maxItems : 0,
      finds: fresh,
      areas: areas,
      finder: one ? fresh.first : null,
    );
  }
}

class NoticeItem {
  const NoticeItem({
    required this.icon,
    required this.name,
    required this.count,
    this.isNew = false,
    this.special = false,
  });
  final String icon;
  final String name;
  final int count;

  /// まだ図鑑にない
  final bool isNew;

  /// めずらしい素材・特別などうぐ
  final bool special;

  int get weight => (special ? 2 : 0) + (isNew ? 1 : 0);
}
