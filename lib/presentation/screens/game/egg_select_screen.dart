import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/growth.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import 'pets_screen.dart' show confirmPartnerChange;
import '../../providers/providers.dart';
import '../../widgets/pet2/pet_sprite.dart';

/// 新しいたまごを選ぶ（Phase 2b）。今のパートナーがおとな以上のときだけ。
/// 前のパートナーはいっしょに暮らし続ける（なかまの画面からいつでもパートナーに戻せる）。
class EggSelectScreen extends ConsumerStatefulWidget {
  const EggSelectScreen({super.key});

  @override
  ConsumerState<EggSelectScreen> createState() => _EggSelectScreenState();
}

class _EggSelectScreenState extends ConsumerState<EggSelectScreen> {
  String? _species;
  final _name = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _adopt() async {
    final s = SpeciesCatalog.byId(_species!);
    final name = _name.text.trim().isEmpty ? s.defaultName : _name.text.trim();
    setState(() => _saving = true);
    if (!await confirmPartnerChange(context, ref)) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    final id = await ref.read(gameActionsProvider).adoptEgg(s.id, name);
    if (!mounted) return;
    setState(() => _saving = false);
    if (id == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('いまは新しいたまごをむかえられません')));
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$nameのたまごがやってきた！')));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final partner = ref.watch(growthProvider);
    final growing = ref
        .watch(petsProvider)
        .where((p) => !p.grownUp)
        .firstOrNull;
    // 開発中は 11 種類すべて選べる（正式に出す種族は後で決める）
    final list = SpeciesCatalog.available(
      includeCandidates: DevTools.showCandidates,
    );
    final selected = _species == null ? null : SpeciesCatalog.byId(_species!);
    return Scaffold(
      appBar: AppBar(title: const Text('新しいたまご')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Text(
                '${partner.name}はこれからもいっしょに暮らします。\n歩いた歩数は、新しいパートナーのたまごに届くようになります。',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, height: 1.5),
              ),
            ),
            Expanded(
              child: GridView.count(
                crossAxisCount: 3,
                padding: const EdgeInsets.all(12),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.78,
                children: [
                  for (final s in list)
                    GestureDetector(
                      onTap: () => setState(() {
                        _species = s.id;
                        _name.text = s.defaultName;
                      }),
                      child: Container(
                        decoration: BoxDecoration(
                          color: _species == s.id
                              ? const Color(0xFFFFF6D8)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            width: _species == s.id ? 3 : 1,
                            color: _species == s.id
                                ? const Color(0xFFF2B33D)
                                : Colors.grey.shade300,
                          ),
                        ),
                        padding: const EdgeInsets.all(6),
                        child: Column(
                          children: [
                            Expanded(child: EggView(species: s, size: 80)),
                            Text(
                              s.stageNames[0],
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 11),
                              maxLines: 2,
                            ),
                            if (!s.initial)
                              const PreparingBadge(small: true, label: '開発中のみ'),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (selected != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  children: [
                    Text(
                      'なにが生まれるかは、育ててのおたのしみ。',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade600,
                      ),
                    ),
                    TextField(
                      controller: _name,
                      maxLength: 10,
                      decoration: const InputDecoration(labelText: 'なまえ'),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: selected == null || _saving || growing != null
                      ? null
                      : _adopt,
                  child: Text(
                    growing != null
                        ? '${growing.name}がおとなになったら選べます'
                        : selected == null
                        ? 'たまごを選んでね'
                        : 'このたまごをむかえる',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 図鑑・なかまで使う：段階の名前
String stageLabel(PetGrowth p) =>
    SpeciesCatalog.byId(p.speciesId).formName(p.stage, p.branch);

/// 図鑑・なかまで使う：段階の順
const stageOrder = GrowthStage.values;
