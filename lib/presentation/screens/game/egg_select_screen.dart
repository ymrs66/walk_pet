import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_care.dart';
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
    final full = !PetCare.hasRoom(PetCare.raising(ref.watch(petsProvider)));
    // 公開する種族だけ（開発中の確認では 11 種族すべて）。島のエリアが開くと選べるようになる
    final list = SpeciesCatalog.available(
      includeCandidates: DevTools.showCandidates,
    );
    final areas = ref.watch(islandProvider).unlocked;
    final selected = _species == null ? null : SpeciesCatalog.byId(_species!);
    return Scaffold(
      appBar: AppBar(title: const Text('新しいたまご')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Text(
                '${partner.name}はこれからもいっしょに暮らします。\n歩いた歩数は、新しいたまご（おさんぽ相棒）に届くようになります。\nなでたり あたためたりしても、すこしずつ そだちます。',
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
                    if (!SpeciesCatalog.unlocked(s, areas))
                      _LockedEgg(key: Key('egg-locked-${s.id}'), species: s)
                    else
                      GestureDetector(
                        key: Key('egg-${s.id}'),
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
                              if (!s.released)
                                const PreparingBadge(
                                  small: true,
                                  label: '開発中のみ',
                                ),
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
                  onPressed:
                      selected == null || _saving || growing != null || full
                      ? null
                      : _adopt,
                  child: Text(
                    growing != null
                        ? '${growing.name}がおとなになったら選べます'
                        : full
                        ? '育成枠が いっぱいです（${PetCare.maxRaising}匹まで）'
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

/// まだ迎えられない種族（島のエリアが開くまで）。たまごの色・もようは出さない
class _LockedEgg extends StatelessWidget {
  const _LockedEgg({super.key, required this.species});
  final SpeciesDef species;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'まだ会えないたまご。島の探索を進めると会えます',
    excludeSemantics: true,
    child: Container(
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade300),
      ),
      padding: const EdgeInsets.all(6),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: Text(
                '？',
                style: TextStyle(fontSize: 36, color: Colors.grey.shade400),
              ),
            ),
          ),
          Text(
            '島の どこかで\nまっているよ',
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
          ),
          if (!species.released)
            const PreparingBadge(small: true, label: '開発中のみ'),
        ],
      ),
    ),
  );
}

/// 図鑑・なかまで使う：段階の名前
String stageLabel(PetGrowth p) =>
    SpeciesCatalog.byId(p.speciesId).formName(p.stage, p.branch);

/// 図鑑・なかまで使う：段階の順
const stageOrder = GrowthStage.values;
