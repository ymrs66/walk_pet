import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/collection/collection.dart';
import '../../../domain/island/island.dart';
import '../../../domain/items/special_items.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/collect_art.dart';
import '../../widgets/pet2/joy_pet.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../game/collection_reveal.dart';

/// 受け取りの表示中（この間は全画面広告を出さない）
final islandRewardShowing = ValueNotifier<bool>(false);

/// 島のできごと（Phase 3-2）：だれが・どこへ・何を見つけたか・得意・交流。
///
/// - 直近 7 日の分（受け取っていない分はそれより前も）を、日ごとにまとめて見せる。
/// - 「まとめて受け取る」は DB の中で 1 回だけ付与する（連打・途中終了でも二重にならない）。
/// - 受け取りを終えて画面を閉じるところが、将来の全画面広告の候補（今は出さない）。
class IslandEventsScreen extends ConsumerStatefulWidget {
  const IslandEventsScreen({super.key});

  @override
  ConsumerState<IslandEventsScreen> createState() => _IslandEventsScreenState();
}

class _IslandEventsScreenState extends ConsumerState<IslandEventsScreen> {
  bool _claiming = false;

  @override
  void initState() {
    super.initState();
    // ここで見た発見は、あとからお知らせで出さない（Phase 6-3d。受け取りの状態は変えない）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final seen = [
        for (final f in ref.read(islandFindsProvider))
          if (!f.notified) (f.date, f.slot),
      ];
      if (seen.isEmpty) return;
      ref.read(gameActionsProvider).markFindsNotified(finds: seen);
    });
  }

  @override
  void dispose() {
    islandRewardShowing.value = false;
    super.dispose();
  }

  Future<void> _claim() async {
    if (_claiming) return;
    setState(() => _claiming = true);
    islandRewardShowing.value = true;
    try {
      final claim = await ref.read(gameActionsProvider).claimIslandFinds();
      if (!mounted || claim.isEmpty) return;
      // はじめてのたからもの（Ver.2.1）は、先に 1 つずつ見せる
      if (claim.newTreasures.isNotEmpty) {
        await showWaitingCollection(context, ref);
        if (!mounted) return;
      }
      if (claim.items.isNotEmpty ||
          claim.specialItems.isNotEmpty ||
          claim.treasures.length > claim.newTreasures.length) {
        await showDialog<void>(
          context: context,
          builder: (c) => _ClaimDialog(claim: claim),
        );
      }
      if (mounted) {
        cheerPet(ref.read(petJoyProvider.notifier), '島のおみやげ、たのしみ！');
      }
    } finally {
      islandRewardShowing.value = false;
      if (mounted) setState(() => _claiming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final finds = ref.watch(islandFindsProvider);
    final pets = {for (final p in ref.watch(petsProvider)) p.id: p};
    final have = {for (final r in ref.watch(collectionProvider)) r.item.key};
    final unclaimed = finds.where((f) => f.claimable).toList();
    final byDate = <String, List<IslandFindRecord>>{};
    for (final f in finds) {
      byDate.putIfAbsent(f.date, () => []).add(f);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('島のできごと')),
      body: finds.isEmpty
          ? const _Empty()
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                for (final e in byDate.entries) ...[
                  _DateHeader(date: e.key, finds: e.value),
                  for (final f in e.value)
                    _FindCard(find: f, pet: pets[f.petId], have: have),
                ],
              ],
            ),
      bottomNavigationBar: unclaimed.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  key: const Key('island-claim'),
                  onPressed: _claiming ? null : _claim,
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: Text(
                    'まとめて受け取る（${unclaimed.length}件・'
                    '${unclaimed.fold(0, (n, f) => n + f.count + (f.giftItem == null ? 0 : 1) + (f.treasureId == null ? 0 : 1))}こ）',
                  ),
                ),
              ),
            ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        'まだ島のできごとはありません。\n'
        '${fmt(IslandConfig.current.stepsPerSlot)}歩ごとに、なかまが島を探索します'
        '（1日${IslandConfig.current.maxSlotsPerDay}回まで）。',
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.grey.shade700, height: 1.6),
      ),
    ),
  );

  static String fmt(int n) => n.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
}

class _DateHeader extends StatelessWidget {
  const _DateHeader({required this.date, required this.finds});
  final String date;
  final List<IslandFindRecord> finds;

  @override
  Widget build(BuildContext context) {
    final d = DateTime.parse(date);
    final open = finds.where((f) => f.claimable).length;
    final got = finds.where((f) => f.found || f.treasureId != null).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
      child: Row(
        children: [
          Text(
            '${d.month}月${d.day}日',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
          ),
          const SizedBox(width: 8),
          Text(
            '探索 ${finds.length}回・発見 $got回',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
          ),
          const Spacer(),
          if (open == 0 &&
              finds.any(
                (f) => f.found || f.giftItem != null || f.treasureId != null,
              ))
            Text(
              '受け取りずみ',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
        ],
      ),
    );
  }
}

class _FindCard extends StatelessWidget {
  const _FindCard({required this.find, required this.pet, required this.have});
  final IslandFindRecord find;
  final PetGrowth? pet;

  /// 持っている思い出の品（`CollectItem.key`）
  final Set<String> have;

  @override
  Widget build(BuildContext context) {
    // 見つからなかった回は、その子の 1 日の話だけ（Phase 6-3a）
    final m = IslandCatalog.materialOrNull(find.materialId);
    final kind = find.eventKind;
    // たからもの（Ver.2.1）：はじめての物は、受け取るまで名前を出さない
    final treasure = Collection.treasure(find.treasureId);
    final known = treasure != null && have.contains(treasure.key);
    return Card(
      elevation: 0,
      color: find.claimable ? const Color(0xFFFFFBEF) : Colors.grey.shade50,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 48,
              height: 48,
              child: PetSprite(
                speciesId: find.speciesId,
                stage: pet?.stage ?? GrowthStage.child,
                branch: pet?.branch,
                form: treasure?.form ?? pet?.form ?? 'normal',
                expression: find.abilityUsed || kind != null || !find.found
                    ? PetExpression.happy
                    : PetExpression.normal,
                size: 48,
                showBadge: false,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    find.story,
                    style: const TextStyle(fontSize: 13, height: 1.45),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (treasure != null)
                        _Chip(
                          known ? '🎁 たからもの　${treasure.name}' : '🎁 たからもの　？？？',
                          color: const Color(0xFFE2DAF8),
                        ),
                      if (m != null)
                        _Chip('${m.icon} ${m.name} ×${find.count}')
                      else if (find.giftItem == null && treasure == null)
                        const _Chip('おさんぽ', color: Color(0xFFE3F1DC)),
                      if (SpecialItems.byId(find.giftItem ?? '')
                          case final gift?)
                        _Chip(
                          '✨ 特別な発見 ${gift.emoji} ${gift.name}',
                          color: const Color(0xFFFFE08A),
                        ),
                      if (m?.rare ?? false)
                        const _Chip('めずらしい', color: Color(0xFFFFE08A)),
                      if (find.abilityUsed)
                        const _Chip('とくい', color: Color(0xFFCDE9FF)),
                      if (kind == IslandEventKind.nakayoshi)
                        const _Chip('なかよし', color: Color(0xFFFFD6E0)),
                      if (kind == IslandEventKind.dekoboko)
                        const _Chip('でこぼこ', color: Color(0xFFE6DAFF)),
                      if (kind == IslandEventKind.together)
                        const _Chip('いっしょ', color: Color(0xFFDDF2DD)),
                      // この回に効いたどうぐ（Phase 4d）
                      for (final id in (find.boost ?? '').split(','))
                        if (SpecialItems.byId(id) case final item?)
                          _Chip(
                            '${item.emoji} ${item.name}',
                            color: const Color(0xFFFFF1C9),
                          ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, {this.color = const Color(0xFFF1F1F1)});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(text, style: const TextStyle(fontSize: 12)),
  );
}

class _ClaimDialog extends StatelessWidget {
  const _ClaimDialog({required this.claim});
  final IslandClaim claim;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('島のおみやげを受け取った！'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Center(child: JoyPet(size: 84)),
          for (final e in claim.items.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Text(
                    IslandCatalog.material(e.key).icon,
                    style: const TextStyle(fontSize: 22),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(IslandCatalog.material(e.key).name)),
                  Text('×${e.value}'),
                  if (claim.newMaterials.contains(e.key))
                    const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: _Chip('NEW', color: Color(0xFFFFE08A)),
                    ),
                ],
              ),
            ),
          // もう持っているたからものに、また出会った（Ver.2.1。はじめての物は演出で見せた）
          for (final e in claim.treasures.entries)
            if (Collection.treasure(e.key) case final i?
                when !claim.newTreasures.contains(e.key))
              Padding(
                key: Key('claim-treasure-${e.key}'),
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    CollectArt(i, size: 32),
                    const SizedBox(width: 8),
                    Expanded(child: Text('また「${i.name}」に 出会った！')),
                  ],
                ),
              ),
          // 特別な発見（Phase 4f）：特殊アイテム
          for (final e in claim.specialItems.entries)
            Padding(
              key: Key('claim-gift-${e.key}'),
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Text(
                    SpecialItems.byId(e.key)?.emoji ?? '✨',
                    style: const TextStyle(fontSize: 22),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '特別な発見！ ${SpecialItems.byId(e.key)?.name ?? e.key}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text('×${e.value}'),
                ],
              ),
            ),
          if (claim.newMaterials.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '新しい素材を図鑑に登録しました',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            'もちもの → 島の素材 で使えます',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('とじる'),
      ),
    ],
  );
}
