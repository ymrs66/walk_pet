import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/growth.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/pet2/pet_sprite.dart';
import 'evolution_overlay.dart';

/// おとなの分岐を選ぶ（Phase 2a）。両方のすがたを見比べてから選ぶ。
/// 選ぶまではこどものままで、歩いた分のエネルギーは貯まり続ける（失われない）。
///
/// Ver.2.1：どの子の成長先かを [petId] で受け取る（パートナー以外の子も選べる）。
/// 開いた時点の子に固定し、途中でパートナーが替わっても、ほかの子を変えない
class BranchSelectScreen extends ConsumerStatefulWidget {
  const BranchSelectScreen({super.key, required this.petId});

  /// 成長先を選ぶ子
  final String petId;

  @override
  ConsumerState<BranchSelectScreen> createState() => _BranchSelectScreenState();
}

class _BranchSelectScreenState extends ConsumerState<BranchSelectScreen> {
  String? _selected;
  bool _saving = false;

  Future<void> _confirm(PetGrowth pet, BranchDef b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true, // 大きい文字でも、最後まで読める
        title: Text('${b.name}に育てる？'),
        content: const Text('一度えらぶと、あとから変えられません。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('もうすこし考える'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('これにする'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    final from = pet.stage;
    final done = await ref.read(gameActionsProvider).chooseBranch(pet.id, b.id);
    if (!mounted) return;
    setState(() => _saving = false);
    if (!done) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('いまは選べませんでした')));
      return;
    }
    final updated = _find(ref.read(petsProvider)) ?? pet;
    await showEvolution(context, pet: updated, from: from);
    await ref.read(gameActionsProvider).markEvolutionSeen(updated.id);
    if (mounted) Navigator.of(context).pop();
  }

  PetGrowth? _find(List<PetGrowth> pets) {
    for (final p in pets) {
      if (p.id == widget.petId) return p;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final pet = _find(ref.watch(petsProvider));
    if (pet == null) {
      // その子がいない（島へ送り出した・初期化した など）：ほかの子では選ばない
      return Scaffold(
        appBar: AppBar(title: const Text('どちらに育てる？')),
        body: const Center(child: Text('この子は いま えらべません')),
      );
    }
    final species = SpeciesCatalog.byId(pet.speciesId);
    final selected = species.branch(_selected);
    return Scaffold(
      appBar: AppBar(title: const Text('どちらに育てる？')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(
                '${pet.name}がおとなになろうとしています。\nすがたを見くらべて、えらんでね。',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, height: 1.5),
              ),
            ),
            Expanded(
              child: Row(
                children: [
                  for (final b in species.branches)
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _selected = b.id),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          margin: const EdgeInsets.all(8),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: _selected == b.id
                                ? const Color(0xFFFFF6D8)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              width: _selected == b.id ? 3 : 1,
                              color: _selected == b.id
                                  ? const Color(0xFFF2B33D)
                                  : Colors.grey.shade300,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              LayoutBuilder(
                                builder: (context, c) => PetSprite(
                                  speciesId: pet.speciesId,
                                  stage: GrowthStage.adult,
                                  branch: b.id,
                                  size: c.maxWidth.clamp(80, 180),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                b.name,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                b.description,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                children: [
                  Text(
                    'えらぶまでは今のすがたのまま。歩いた分はちゃんと貯まります。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed:
                          selected == null || _saving || !pet.branchPending
                          ? null
                          : () => _confirm(pet, selected),
                      child: Text(
                        selected == null ? 'どちらかをタップ' : '${selected.name}に育てる',
                      ),
                    ),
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
