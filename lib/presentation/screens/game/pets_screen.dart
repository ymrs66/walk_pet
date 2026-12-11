import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/pet2/pet_sprite.dart';
import 'egg_select_screen.dart';
import 'home_tab.dart' show fmtNumber;

/// なかま（Phase 2b）：育てたペットの一覧。どの子もパートナーに戻せる。
/// パートナーは 1 体だけ。替える前に同期して、それまでの歩数は今のパートナーに入れる。
class PetsScreen extends ConsumerWidget {
  const PetsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pets = ref.watch(petsProvider);
    final partner = ref.watch(growthProvider);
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
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: partner.grownUp
                      ? () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const EggSelectScreen(),
                          ),
                        )
                      : null,
                  icon: const Icon(Icons.egg_alt_outlined),
                  label: Text(
                    partner.grownUp
                        ? '新しいたまごをむかえる'
                        : 'パートナーがおとなになると、新しいたまごをむかえられます',
                  ),
                ),
              ],
            ),
    );
  }
}
