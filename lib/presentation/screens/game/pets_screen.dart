import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_care.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../../widgets/pet2/pet_status.dart';
import '../../../domain/help/help_topics.dart';
import '../help/help_widgets.dart';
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
    // 文字を大きくしているとき（約 1.25 倍より大きい）は「この子とおさんぽする」を本文の下に置く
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
      appBar: AppBar(
        title: const Text('なかま'),
        actions: [
          // おさんぽ相棒と切り替えの説明（Ver.2.1。ホームのⓘ・ヘルプと同じ文）
          IconButton(
            key: const Key('pets-partner-info'),
            tooltip: 'おさんぽ相棒と なかまの説明',
            icon: const Icon(Icons.info_outline),
            onPressed: () => showHelpTopic(context, HelpTopics.partner),
          ),
        ],
      ),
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
                                          key: Key('pets-partner-chip'),
                                          label: Text('👣 いっしょにおさんぽ中'),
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
                                  // 「この子とおさんぽする」は長いので、いつも本文の下に置く
                                  if (!p.isPartner && (largeText || !p.isFree))
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: _action(context, ref, p),
                                    ),
                                ],
                              ),
                            ),
                            if (!p.isPartner && !largeText && p.isFree)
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

  /// カードのボタン：育成中は「この子とおさんぽする」、島で自由に暮らす子は「お迎えする」
  Widget _action(BuildContext context, WidgetRef ref, PetGrowth p) => p.isFree
      ? TextButton(
          key: Key('welcome-${p.id}'),
          onPressed: () => welcomeBackFlow(context, ref, p),
          child: const Text('お迎えする'),
        )
      : _partnerButton(context, ref, p);

  /// 「この子とおさんぽする」ボタン（同期して確認してから替える）
  Widget _partnerButton(BuildContext context, WidgetRef ref, PetGrowth p) {
    return TextButton(
      key: Key('walk-with-${p.id}'),
      onPressed: () => walkWithFlow(context, ref, p),
      child: const Text('この子とおさんぽする'),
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

/// 処理中の「この子とおさんぽする」（連打で 2 回替えない）
bool _walkBusy = false;

/// 「この子とおさんぽする」（Ver.2.1）：おさんぽ相棒（歩数が入る子）を [pet] に替える。
/// **相棒が替わるのは、ここ（と新しいたまご）だけ**。ホームで見る子を切り替えても替わらない。
/// まず「〇〇とおさんぽする？」と聞き（[askWalkWith]）、そのあと、いままでの歩数を
/// 今の相棒へ入れてから替える（[confirmPartnerChange]）。替えたら true
Future<bool> walkWithFlow(
  BuildContext context,
  WidgetRef ref,
  PetGrowth pet,
) async {
  if (_walkBusy) return false;
  _walkBusy = true;
  try {
    if (!await askWalkWith(context, pet.name)) return false;
    if (!context.mounted) return false;
    if (!await confirmPartnerChange(context, ref)) return false;
    final ok = await ref.read(gameActionsProvider).setPartner(pet.id);
    if (!context.mounted) return ok;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('walk-with-done'),
          content: Text(ok ? '${pet.name}とおさんぽすることになったよ！' : '替えられませんでした'),
        ),
      );
    return ok;
  } finally {
    _walkBusy = false;
  }
}

/// 「この子とおさんぽする」を押したときの確認（Ver.2.1）。おさんぽするなら true
Future<bool> askWalkWith(BuildContext context, String name) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      key: const Key('walk-with-ask'),
      scrollable: true, // 大きい文字でも、最後まで読める
      title: Text('$nameとおさんぽする？'),
      content: Text('これから歩いた歩数は、$nameの成長に使われるよ。'),
      actions: [
        TextButton(
          key: const Key('walk-with-cancel'),
          onPressed: () => Navigator.pop(c, false),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: const Key('walk-with-ok'),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('おさんぽする'),
        ),
      ],
    ),
  );
  return go ?? false;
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
        '今日のうちに読みこめたとき、新しいおさんぽ相棒に届きます。\n'
        '少し待ってから替えると、今のおさんぽ相棒に届きます。',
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
