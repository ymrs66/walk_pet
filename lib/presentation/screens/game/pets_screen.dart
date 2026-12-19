import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_care.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../../widgets/pet2/pet_status.dart';
import 'egg_select_screen.dart';
import 'home_tab.dart' show fmtNumber;
import 'pet_care.dart';

/// なかま（Phase 2b）：育てたペットの一覧。どの子もパートナーに戻せる。
/// パートナーは 1 体だけ。替える前に同期して、それまでの歩数は今のパートナーに入れる。
class PetsScreen extends ConsumerWidget {
  const PetsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pets = ref.watch(petsProvider);
    // 文字を大きくしているとき（約 1.25 倍より大きい）は「パートナーに」を本文の下に置く
    // （横に並べると本文の幅が狭くなり、不自然に折り返すため）
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 20;
    // 育成途中の子（いれば 1 匹。その子がおとなになるまで新しいたまごは迎えない）
    final growing = ref
        .watch(petsProvider)
        .where((p) => !p.grownUp)
        .firstOrNull;
    final supported = ref.watch(growthSupportedProvider);
    final raising = PetCare.raising(pets);
    final free = PetCare.free(pets);
    return Scaffold(
      appBar: AppBar(title: const Text('なかま')),
      body: !supported
          ? const Center(child: Text('この保存の状態では、なかまの機能は使えません'))
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _GroupTitle(
                  '育成中のなかま  $raising / ${PetCare.maxRaising}',
                  key: const Key('group-raising'),
                  note: PetCare.hasRoom(raising)
                      ? null
                      : '育成枠が いっぱいです。プロフィールから「島で暮らしてもらう」と 枠があきます',
                ),
                for (final p in [
                  ...pets.where((p) => !p.isFree),
                  ...pets.where((p) => p.isFree),
                ]) ...[
                  if (p.isFree && p == pets.firstWhere((x) => x.isFree))
                    _GroupTitle(
                      '島で自由に暮らす仲間  $free匹',
                      key: const Key('group-free'),
                    ),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    // タップでプロフィール（Phase 4h）
                    child: InkWell(
                      key: Key('pet-card-${p.id}'),
                      onTap: () => openPetStatus(context, ref, p),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            PetSprite(
                              speciesId: p.speciesId,
                              stage: p.stage,
                              branch: p.branch,
                              form: p.form,
                              size: 72,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // 文字を大きくしたとき：名前とチップは、まとまりごとに折り返す
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 2,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        p.name,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      if (p.isPartner)
                                        const Chip(
                                          label: Text('パートナー'),
                                          visualDensity: VisualDensity.compact,
                                        ),
                                    ],
                                  ),
                                  Text(
                                    '${SpeciesCatalog.byId(p.speciesId).name}・${stageLabel(p)}',
                                    style: TextStyle(
                                      color: Colors.grey.shade700,
                                    ),
                                  ),
                                  // 「なかよし ♥♥♡」と「そだち 123」の間で折り返す（ハートの途中で切れない）
                                  Wrap(
                                    spacing: 12,
                                    children: [
                                      Text(
                                        'なかよし ${'♥' * p.hearts}${'♡' * (5 - p.hearts)}',
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                      Text(
                                        'そだち ${fmtNumber(p.energy)}',
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                      PetStatusText(pet: p),
                                    ],
                                  ),
                                  if (!p.isPartner && largeText)
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: _action(context, ref, p),
                                    ),
                                ],
                              ),
                            ),
                            if (!p.isPartner && !largeText)
                              _action(context, ref, p),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('adopt-egg'),
                  onPressed: growing != null
                      ? null
                      : !PetCare.hasRoom(raising)
                      ? () => showSlotsFull(context, raising)
                      : () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const EggSelectScreen(),
                          ),
                        ),
                  icon: const Icon(Icons.egg_alt_outlined),
                  label: Text(
                    growing == null
                        ? '新しいたまごをむかえる'
                        : '${growing.name}（${stageLabel(growing)}）がおとなになると、新しいたまごをむかえられます',
                  ),
                ),
              ],
            ),
    );
  }

  /// カードのボタン：育成中は「パートナーに」、島で自由に暮らす子は「お迎えする」
  Widget _action(BuildContext context, WidgetRef ref, PetGrowth p) => p.isFree
      ? TextButton(
          key: Key('welcome-${p.id}'),
          onPressed: () => welcomeBackFlow(context, ref, p),
          child: const Text('お迎えする'),
        )
      : _partnerButton(context, ref, p);

  /// 「パートナーに」ボタン（同期して確認してから替える）
  Widget _partnerButton(BuildContext context, WidgetRef ref, PetGrowth p) {
    return TextButton(
      onPressed: () async {
        if (!await confirmPartnerChange(context, ref)) {
          return;
        }
        final ok = await ref.read(gameActionsProvider).setPartner(p.id);
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ok ? '${p.name}がパートナーになりました' : '替えられませんでした')),
        );
      },
      child: const Text('パートナーに'),
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text, {super.key, this.note});
  final String text;
  final String? note;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 10, 6, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
        if (note != null)
          Text(
            note!,
            style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
          ),
      ],
    ),
  );
}

/// パートナーを替える前（新しいたまごも）：歩数を読み、読めなかったら替えてよいか聞く。
/// 替えてよければ true。
Future<bool> confirmPartnerChange(BuildContext context, WidgetRef ref) async {
  final synced = await ref.read(gameActionsProvider).syncBeforePartnerChange();
  if (synced || !context.mounted) return synced;
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true, // 大きい文字でも、最後まで読める
      title: const Text('歩数を読みこめませんでした'),
      content: const Text(
        'いま替えると、まだ読みこめていない歩数は、'
        '今日のうちに読みこめたとき、新しいパートナーに届きます。\n'
        '少し待ってから替えると、今のパートナーに届きます。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('あとにする'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('替える'),
        ),
      ],
    ),
  );
  return go ?? false;
}
