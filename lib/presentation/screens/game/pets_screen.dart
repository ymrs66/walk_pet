import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/pet2/pet_sprite.dart';
import 'egg_select_screen.dart';
import 'home_tab.dart' show fmtNumber;
import 'profile_screen.dart';

/// なかま（Phase 2b）：育てたペットの一覧。どの子もパートナーに戻せる。
/// パートナーは 1 体だけ。替える前に同期して、それまでの歩数は今のパートナーに入れる。
class PetsScreen extends ConsumerWidget {
  const PetsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pets = ref.watch(petsProvider);
    // 育成途中の子（いれば 1 匹。その子がおとなになるまで新しいたまごは迎えない）
    final growing = ref
        .watch(petsProvider)
        .where((p) => !p.grownUp)
        .firstOrNull;
    final supported = ref.watch(growthSupportedProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('なかま')),
      body: !supported
          ? const Center(child: Text('この保存の状態では、なかまの機能は使えません'))
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                for (final p in pets)
                  Card(
                    clipBehavior: Clip.antiAlias,
                    // タップでプロフィール（Phase 4h）
                    child: InkWell(
                      key: Key('pet-card-${p.id}'),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              ProfileScreen(speciesId: p.speciesId, petId: p.id),
                        ),
                      ),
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
                                Row(
                                  children: [
                                    Text(
                                      p.name,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    if (p.isPartner) ...[
                                      const SizedBox(width: 6),
                                      const Chip(
                                        label: Text('パートナー'),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ],
                                  ],
                                ),
                                Text(
                                  '${SpeciesCatalog.byId(p.speciesId).name}・${stageLabel(p)}',
                                  style: TextStyle(color: Colors.grey.shade700),
                                ),
                                Text(
                                  'なかよし ${'♥' * p.hearts}${'♡' * (5 - p.hearts)}　そだち ${fmtNumber(p.energy)}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          if (!p.isPartner)
                            TextButton(
                              onPressed: () async {
                                if (!await confirmPartnerChange(context, ref)) {
                                  return;
                                }
                                final ok = await ref
                                    .read(gameActionsProvider)
                                    .setPartner(p.id);
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      ok
                                          ? '${p.name}がパートナーになりました'
                                          : '替えられませんでした',
                                    ),
                                  ),
                                );
                              },
                              child: const Text('パートナーに'),
                            ),
                        ],
                      ),
                    ),
                    ),
                  ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: growing == null
                      ? () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const EggSelectScreen(),
                          ),
                        )
                      : null,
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
}

/// パートナーを替える前（新しいたまごも）：歩数を読み、読めなかったら替えてよいか聞く。
/// 替えてよければ true。
Future<bool> confirmPartnerChange(BuildContext context, WidgetRef ref) async {
  final synced = await ref.read(gameActionsProvider).syncBeforePartnerChange();
  if (synced || !context.mounted) return synced;
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('歩数を読みこめませんでした'),
      content: const Text(
        'いま替えると、まだ読みこめていない歩数は、'
        '次に読みこめたときに新しいパートナーに届きます。\n'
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
