import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/island/island.dart';
import '../../../domain/island/material_guide.dart';
import '../../../domain/items/special_items.dart';
import '../../../domain/pets/gift_taste.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../providers/tab_request.dart';

/// 島の素材のくわしい説明（図鑑・もちもの共通。Phase 6-3b）。見つけた素材だけを開く。
/// [openInventory]：「もちものを見る」を出す（図鑑から開いたとき）
Future<void> showMaterialDetail(
  BuildContext context,
  IslandMaterial m, {
  bool openInventory = true,
}) => showDialog<void>(
  context: context,
  builder: (_) => Consumer(
    builder: (context, ref, _) {
      final count = ref.watch(islandItemsProvider)[m.id] ?? 0;
      final found = ref.watch(discoveriesProvider);
      // おくってわかった好みだけ（出会っていない種族がいることも書かない）
      final tastes = [
        for (final s in SpeciesCatalog.all)
          if (found.contains(DiscoveryKey.species(s.id)) &&
              GiftTastes.known(found, s.id, m.id))
            '${s.name}：${GiftTastes.of(s.id, m.id).mark}'
                '${GiftTastes.of(s.id, m.id).label}',
      ];
      return _DetailDialog(
        icon: m.icon,
        name: m.name,
        description: m.description,
        rows: [
          ('分類', m.use.label),
          ('めずらしさ', MaterialGuide.rarity(m)),
          ('使い道', MaterialGuide.usage(m)),
          if (MaterialGuide.effect(m) case final e?) ('使うと', e),
          if (m.use == MaterialUse.gift)
            (
              'わかっている好み',
              tastes.isEmpty ? 'まだ わからない（おくると わかるよ）' : tastes.join('\n'),
            ),
          ('手に入れ方', MaterialGuide.source(m)),
          ('使える画面', MaterialGuide.place(m)),
          ('持っている数', '$countこ'),
        ],
        onOpen: openInventory && count > 0
            ? () => openInventoryTab(ref, InventoryTab.materials)
            : null,
      );
    },
  ),
);

/// 特別などうぐのくわしい説明（手に入れたことのある物だけを開く）
Future<void> showSpecialItemDetail(
  BuildContext context,
  SpecialItem i, {
  bool openInventory = true,
}) => showDialog<void>(
  context: context,
  builder: (_) => Consumer(
    builder: (context, ref, _) {
      final count = ref.watch(specialItemsProvider)[i.id] ?? 0;
      return _DetailDialog(
        icon: i.emoji,
        name: i.name,
        description: i.description,
        rows: [
          ('分類', '特別などうぐ'),
          (
            '手に入れ方',
            'ちいさな目標の ごほうび'
                '${i.id == IslandGift.itemId ? '\n島の探索での 特別な発見（ごくたまに）' : ''}',
          ),
          ('使える画面', 'もちもの → どうぐ'),
          ('持っている数', '$countこ'),
        ],
        onOpen: openInventory && count > 0
            ? () => openInventoryTab(ref, InventoryTab.tools)
            : null,
      );
    },
  ),
);

class _DetailDialog extends StatelessWidget {
  const _DetailDialog({
    required this.icon,
    required this.name,
    required this.description,
    required this.rows,
    this.onOpen,
  });
  final String icon;
  final String name;
  final String description;
  final List<(String, String)> rows;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('material-detail'),
    scrollable: true,
    title: Column(
      children: [
        Text(icon, style: const TextStyle(fontSize: 52)),
        Text(
          name,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ],
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(description, style: const TextStyle(height: 1.5)),
        const SizedBox(height: 12),
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                ),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
    actions: [
      if (onOpen != null)
        TextButton(
          key: const Key('detail-open-inventory'),
          onPressed: () {
            onOpen!();
            Navigator.of(context).pop();
          },
          child: const Text('もちものを見る'),
        ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('とじる'),
      ),
    ],
  );
}
