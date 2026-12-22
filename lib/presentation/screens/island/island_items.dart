import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/clock.dart';
import '../../../domain/island/island.dart';
import '../../../domain/island/material_guide.dart';
import '../../../domain/pets/bond.dart';
import '../../../domain/pets/gift_taste.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/appetite.dart';
import '../../../domain/pets/mood.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/personality.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../../widgets/pet2/pet_status.dart';
import '../game/pet_care.dart';
import 'gift_reaction.dart';
import 'material_detail.dart';

/// もちもの → 島の素材（Phase 3-3）。たべもの・おくりもの・コレクションに分けて見せる。
/// 食材（おさんぽのおみやげ）とは別の ID・別の表で持つ。
class IslandItemsView extends ConsumerWidget {
  const IslandItemsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(islandItemsProvider);
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            'まだ島の素材はありません。\n島のできごとで受け取ると、ここに入ります。',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade700, height: 1.6),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        for (final use in MaterialUse.values) ...[
          if (IslandCatalog.materials.any(
            (m) => m.use == use && (items[m.id] ?? 0) > 0,
          )) ...[
            _Section(use: use),
            for (final m in IslandCatalog.materials)
              if (m.use == use && (items[m.id] ?? 0) > 0)
                _ItemTile(material: m, count: items[m.id]!),
          ],
        ],
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.use});
  final MaterialUse use;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
    child: Row(
      children: [
        Text(
          use.label,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(switch (use) {
            MaterialUse.food => 'ホームにいる子と いっしょに食べる（なかよし度アップ）',
            MaterialUse.gift => 'だれか 1 匹におくる（好みは 種族によって ちがう）',
            MaterialUse.collection => '集めてながめる（なくならない）',
          }, style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
        ),
      ],
    ),
  );
}

class _ItemTile extends ConsumerWidget {
  const _ItemTile({required this.material, required this.count});
  final IslandMaterial material;
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // たべものは、ホームで見ている子と食べる（Ver.2.1。Step 2 ではいつもパートナー）
    final partner = ref.watch(homePetProvider);
    final canEat = partner.stage != GrowthStage.egg;
    return Card(
      elevation: 0,
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        key: Key('island-item-${material.id}'),
        isThreeLine: true,
        // 押すと、図鑑と同じくわしい説明
        onTap: () =>
            showMaterialDetail(context, material, openInventory: false),
        leading: Text(material.icon, style: const TextStyle(fontSize: 30)),
        title: Text(
          '${material.name}  ×$count${material.rare ? '  ★めずらしい' : ''}',
        ),
        subtitle: Text(
          '${material.description}\n${MaterialGuide.short(material)}',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: switch (material.use) {
          MaterialUse.food => FilledButton.tonal(
            onPressed: canEat
                // 押した瞬間の子に決める（反応・保存まで同じ子）
                ? () => useIslandItem(context, ref, material, partner)
                : null,
            child: const Text('食べる'),
          ),
          MaterialUse.gift => FilledButton.tonal(
            onPressed: () async {
              final to = await pickGiftTarget(context, ref, material);
              if (to != null && context.mounted) {
                await useIslandItem(context, ref, material, to);
              }
            },
            child: const Text('おくる'),
          ),
          MaterialUse.collection => null,
        },
      ),
    );
  }
}

/// 素材を使って、ペットの反応を見せる
Future<void> useIslandItem(
  BuildContext context,
  WidgetRef ref,
  IslandMaterial m,
  PetGrowth pet,
) async {
  final r = await ref.read(gameActionsProvider).useIslandItem(m.id, pet.id);
  if (!context.mounted) return;
  // おくりもの：好みに合わせた反応を見せる（Phase 6-3b）
  if (r?.taste != null) {
    playGiftSe(ref, r!.taste!);
    return showGiftReaction(context, pet: pet, material: m, result: r);
  }
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        content: Text(
          r == null
              ? '使えませんでした'
              : r.refused != null
              ? '${pet.name}「${r.refused}」\n${Appetite.guide}（素材は へっていません）'
              : '${pet.name}といっしょに${m.name}を食べた！ なかよし +${r.gained}　満腹度も少し回復',
        ),
      ),
    );
}

/// おくってわかった好み（まだなら、まだ）
String _tasteHint(Set<String> found, String speciesId, IslandMaterial m) {
  if (!GiftTastes.known(found, speciesId, m.id)) return '好みは まだ わからない';
  final t = GiftTastes.of(speciesId, m.id);
  return '${t.mark} ${t.label}（+${GiftTastes.gain(speciesId, m)}）';
}

/// おくる相手を選ぶ（たまごにはおくれない）
Future<PetGrowth?> pickGiftTarget(
  BuildContext context,
  WidgetRef ref,
  IslandMaterial m,
) {
  final pets = ref
      .read(petsProvider)
      .where((p) => p.stage != GrowthStage.egg)
      .toList();
  final found = ref.read(discoveriesProvider);
  return showModalBottomSheet<PetGrowth>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('${m.icon} ${m.name}を、だれにおくる？'),
          ),
          if (pets.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text('おくれる子がいません（たまごにはおくれません）'),
            ),
          for (final p in pets)
            ListTile(
              leading: SizedBox(
                width: 44,
                height: 44,
                child: PetSprite(
                  speciesId: p.speciesId,
                  stage: p.stage,
                  branch: p.branch,
                  form: p.form,
                  size: 44,
                  showBadge: false,
                ),
              ),
              title: Text(p.isPartner ? '${p.name}（👣 おさんぽ相棒）' : p.name),
              subtitle: Text(
                'なかよし ${p.affinity}　${_tasteHint(found, p.speciesId, m)}',
              ),
              onTap: () => Navigator.of(c).pop(p),
            ),
        ],
      ),
    ),
  );
}

/// 島の住人とのふれあい（Phase 3-4）：おしゃべり・なでる・おくりもの。
/// なでたときの反応は、ホームと同じ性格・機嫌の決まり（Phase 4e。回数・下がる上限も共通）
Future<void> showResidentSheet(
  BuildContext context,
  WidgetRef ref,
  PetGrowth pet,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (c) => _ResidentSheet(petId: pet.id),
);

class _ResidentSheet extends ConsumerStatefulWidget {
  const _ResidentSheet({required this.petId});
  final String petId;

  @override
  ConsumerState<_ResidentSheet> createState() => _ResidentSheetState();
}

class _ResidentSheetState extends ConsumerState<_ResidentSheet> {
  PatOutcome? _pat;

  /// おくりものをもらったときの反応（[_giftSeq] が変わるたびに 1 回動く）
  GiftTaste? _gifted;
  int _giftSeq = 0;
  String? _reply;

  @override
  Widget build(BuildContext context) {
    final pets = ref.watch(petsProvider);
    final pet = pets.where((p) => p.id == widget.petId).firstOrNull;
    if (pet == null) return const SizedBox.shrink();
    final today = AppClock.now();
    final date = '${today.year}-${today.month}-${today.day}';
    final ability = IslandCatalog.abilities[pet.speciesId];
    final mates = [
      for (final o in pets)
        if (o.id != pet.id)
          ?IslandTalk.about(pet.speciesId, o.speciesId, o.name),
    ];
    final items = ref.watch(islandItemsProvider);
    final gifts = [
      for (final m in IslandCatalog.materials)
        if (m.use == MaterialUse.gift && (items[m.id] ?? 0) > 0) m,
    ];
    final egg = pet.stage == GrowthStage.egg;
    final bond = BondLevel.of(pet.affinity).label;
    final asleep = ref.watch(petStatusProvider(pet.id)).mood == PetMood.asleep;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_pat == null && _gifted != null)
              GiftReaction(key: ValueKey(_giftSeq), pet: pet, taste: _gifted!)
            else
              PetSprite(
                speciesId: pet.speciesId,
                stage: pet.stage,
                branch: pet.branch,
                form: pet.form,
                expression:
                    _pat?.expression ??
                    (asleep ? PetExpression.sleep : PetExpression.normal),
                size: 120,
                showBadge: false,
              ),
            if (_pat != null)
              Text(
                _pat!.reaction.symbol,
                key: const Key('resident-mood'),
                style: const TextStyle(fontSize: 18),
              ),
            Text(
              pet.name,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              'なかよし ${pet.affinity}${bond == null ? '' : '（$bond）'}　せいかく：${Personalities.of(pet.speciesId).label}\n住んでいる場所：'
              '${IslandCatalog.area(IslandRules.homeArea(pet.speciesId, ref.watch(islandProvider).unlocked)).name}',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                PetStatusText(pet: pet),
                TextButton(
                  key: const Key('resident-status'),
                  onPressed: () => openPetStatus(context, ref, pet),
                  child: const Text('ステータス'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEF),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _reply != null
                    ? _reply!
                    : egg
                    ? '……（たまごの中で、すやすや眠っている）'
                    : asleep
                    ? '「すぅ……すぅ……」（ぐっすり眠っている）'
                    : '「${IslandTalk.line(pet.speciesId, pet.id, date)}」'
                          '${mates.isEmpty ? '' : '\n「${mates.first}」'}',
                style: const TextStyle(height: 1.5),
              ),
            ),
            if (ability != null && ability.description != '（準備中）') ...[
              const SizedBox(height: 6),
              Text(
                'とくい：${ability.name}　${ability.description}',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonal(
                    key: const Key('resident-pet'),
                    onPressed: () async {
                      final o = await ref
                          .read(gameActionsProvider)
                          .pat(pet.id, asleep);
                      if (!mounted || o == null) return;
                      setState(() {
                        _pat = o;
                        _reply =
                            '「${o.line}」'
                            '${o.gained ? '　なかよし +1' : ''}'
                            '${o.sulked ? '　なかよし −1' : ''}'
                            '${o.growth > 0 ? '　そだち +${o.growth}' : ''}';
                      });
                    },
                    child: const Text('なでる'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: egg || gifts.isEmpty
                        ? null
                        : () => _gift(context, pet, gifts),
                    child: Text(gifts.isEmpty ? 'おくりもの（なし）' : 'おくりもの'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            PetCareActions(pet: pet),
          ],
        ),
      ),
    );
  }

  Future<void> _gift(
    BuildContext context,
    PetGrowth pet,
    List<IslandMaterial> gifts,
  ) async {
    final m = await showModalBottomSheet<IslandMaterial>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final g in gifts)
              ListTile(
                leading: Text(g.icon, style: const TextStyle(fontSize: 26)),
                title: Text(
                  '${g.name}  ×${ref.read(islandItemsProvider)[g.id]}',
                ),
                subtitle: Text(
                  _tasteHint(ref.read(discoveriesProvider), pet.speciesId, g),
                ),
                onTap: () => Navigator.of(c).pop(g),
              ),
          ],
        ),
      ),
    );
    if (m == null || !mounted) return;
    final r = await ref.read(gameActionsProvider).useIslandItem(m.id, pet.id);
    if (!mounted || r?.taste == null) return;
    playGiftSe(ref, r!.taste!);
    setState(() {
      _pat = null;
      _gifted = r.taste;
      _giftSeq++;
      _reply = '${giftLine(pet, m, r.taste!)}\n${giftResultText(m, r)}';
    });
  }
}
