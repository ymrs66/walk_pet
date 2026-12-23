import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/collection/collection.dart';
import '../../../domain/island/island.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../widgets/collect_art.dart';
import '../../widgets/big_text.dart';
import 'dream_dialog.dart';

/// 図鑑の「思い出」（Ver.2.1。報告書 178 §7）：たからもの（姿ごとに 3 つ）と、きねんひん。
/// まだの物は影だけ。押すと、入手のヒントを出す
class CollectionView extends ConsumerWidget {
  const CollectionView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final have = {for (final r in ref.watch(collectionProvider)) r.item.key: r};
    final found = ref.watch(discoveriesProvider);
    int count(List<CollectItem> items) =>
        items.where((i) => have.containsKey(i.key)).length;
    Widget grid(List<CollectItem> items) => LayoutBuilder(
      builder: (context, c) {
        // 文字がとても大きいときは 2 列（名前が細切れにならないように）
        final n = MediaQuery.textScalerOf(context).scale(10) >= 15 ? 2 : 3;
        final w = (c.maxWidth - 8 * (n - 1)) / n;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final i in items)
              SizedBox(
                width: w,
                child: _Cell(item: i, record: have[i.key]),
              ),
          ],
        );
      },
    );
    return ListView(
      key: const Key('zukan-memories'),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 28),
      children: [
        _Head(
          'たからもの',
          count(Collection.treasures),
          Collection.treasures.length,
        ),
        const _Note('ゆめのすがたの子と 歩くと、島の探索で 見つかることがあるよ'),
        const Align(alignment: Alignment.centerLeft, child: DreamHelpButton()),
        for (final f in DreamForm.all) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
            child: Text(
              formKnown(f.id, found, have.values)
                  ? '${f.emoji} ${f.name}'
                  : '？？？の すがた',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
          grid(Collection.treasuresOf(f.id)),
        ],
        const SizedBox(height: 22),
        _Head(
          'きねんひん',
          count(Collection.keepsakes),
          Collection.keepsakes.length,
        ),
        const _Note('はじめての うれしい日に、ひとりでに届くよ'),
        const SizedBox(height: 8),
        grid(Collection.keepsakes),
      ],
    );
  }
}

/// その姿に会ったことがあるか。変身の記録か、その姿で見つけたたからものがあれば「ある」
/// （持っているのに「？？？」と出ないように）
bool formKnown(String form, Set<String> found, Iterable<CollectRecord> have) =>
    found.contains(DiscoveryKey.form(form)) ||
    have.any((r) => r.item.form == form);

class _Head extends StatelessWidget {
  const _Head(this.title, this.count, this.total);
  final String title;
  final int count;
  final int total;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Text(
      '$title  $count / $total',
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
    child: Text(
      text,
      style: TextStyle(fontSize: 12, color: Colors.grey.shade700, height: 1.4),
    ),
  );
}

class _Cell extends StatelessWidget {
  const _Cell({required this.item, required this.record});
  final CollectItem item;
  final CollectRecord? record;

  @override
  Widget build(BuildContext context) {
    final r = record;
    return Semantics(
      button: true,
      label: r == null ? 'まだ見つけていない物。押すとヒント' : item.name,
      excludeSemantics: true,
      child: Material(
        color: r == null ? const Color(0xFFECEEE8) : const Color(0xFFFFFBEF),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: Key('memory-${item.id}'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => showCollectDetail(context, item),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
            child: Column(
              children: [
                CollectArt(item, size: 64, silhouette: r == null),
                const SizedBox(height: 4),
                Text(
                  r == null ? '？？？' : item.lines,
                  textAlign: TextAlign.center,
                  maxLines: linesFor(context, 3),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, height: 1.3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// くわしい画面。まだの物は、影と入手のヒントだけ（名前・説明は出さない）
Future<void> showCollectDetail(BuildContext context, CollectItem item) =>
    showDialog<void>(
      context: context,
      builder: (_) => Consumer(
        builder: (context, ref, _) {
          final r = ref
              .watch(collectionProvider)
              .where((r) => r.item.key == item.key)
              .firstOrNull;
          final formFound =
              item.form != null &&
              formKnown(
                item.form!,
                ref.watch(discoveriesProvider),
                ref.watch(collectionProvider),
              );
          return AlertDialog(
            key: const Key('memory-detail'),
            scrollable: true,
            title: Column(
              children: [
                CollectArt(item, size: 128, silhouette: r == null),
                const SizedBox(height: 6),
                Text(
                  r == null ? '？？？' : item.name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (r == null) ...[
                  const Text(
                    '💡 見つけるヒント',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    Collection.hintOf(item, formFound: formFound),
                    key: const Key('memory-hint'),
                    style: const TextStyle(height: 1.6),
                  ),
                ] else ...[
                  Text(item.description, style: const TextStyle(height: 1.5)),
                  const SizedBox(height: 12),
                  for (final (label, value) in memoryRows(r))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.grey.shade700,
                            ),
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
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('とじる'),
              ),
            ],
          );
        },
      ),
    );

/// 残っている記録だけを並べる（分からないことは、書かない）
List<(String, String)> memoryRows(CollectRecord r) {
  final treasure = r.item.kind == CollectKind.treasure;
  final date = DateTime.tryParse(r.firstDate ?? '');
  final form = DreamForm.all.where((f) => f.id == r.form).firstOrNull;
  final area = IslandCatalog.areas.where((a) => a.id == r.areaId).firstOrNull;
  return [
    if (date != null)
      (treasure ? '見つけた日' : '届いた日', '${date.year}年${date.month}月${date.day}日'),
    if (r.source == CollectRecord.transfer) ('いつの 思い出？', '前の端末からの 思い出'),
    if (r.petName != null)
      (
        treasure ? '見つけた子' : 'いっしょにいた子',
        '${r.petName}${form == null ? '' : '（${form.emoji} ${form.name}）'}',
      ),
    if (area != null) ('見つけた場所', area.name),
    if (treasure) ('出会った回数', '${r.count}回'),
  ];
}
