import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/island/island.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';

/// 開発用：住人と探索の結果（Phase 3 簡易版は計算だけ。受け取り・保存はしない）。
/// 歩数を変えて、回数の上限・住人の得意・相性のイベントを見る。
class IslandExploreDevScreen extends ConsumerStatefulWidget {
  const IslandExploreDevScreen({super.key});

  @override
  ConsumerState<IslandExploreDevScreen> createState() =>
      _IslandExploreDevScreenState();
}

class _IslandExploreDevScreenState
    extends ConsumerState<IslandExploreDevScreen> {
  double _steps = 8000;
  int _day = 0;

  @override
  Widget build(BuildContext context) {
    final island = ref.watch(islandProvider);
    final pets = ref.watch(petsProvider);
    final date = DateTime(2026, 12, 11).add(Duration(days: _day));
    final d =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final explorers = [
      for (final p in pets)
        IslandExplorer(
          id: p.id,
          name: p.name,
          speciesId: p.speciesId,
          stage: p.stage,
          affinity: p.affinity,
        ),
    ];
    final finds = IslandExploration.explore(
      date: d,
      steps: _steps.round(),
      unlocked: island.unlocked,
      explorers: explorers,
    );
    String name(String id) => pets.firstWhere((p) => p.id == id).name;
    return Scaffold(
      appBar: AppBar(title: const Text('住人・探索結果（開発用）')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            '住人（パートナー以外）',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          for (final p in pets)
            Text(
              '${p.isPartner ? '★パートナー' : '住人'}　${p.name}'
              '（${SpeciesCatalog.byId(p.speciesId).name}・${p.stage.name}）'
              '　場所：${IslandCatalog.area(IslandRules.homeArea(p.speciesId, island.unlocked)).name}'
              '　とくい：${IslandCatalog.abilities[p.speciesId]?.name ?? 'なし'}',
              style: const TextStyle(fontSize: 12),
            ),
          const Divider(),
          Text(
            'その日の歩数 ${_steps.round()} 歩 → 探索 ${IslandConfig.current.slotsFor(_steps.round())} 回（1 日 ${IslandConfig.current.maxSlotsPerDay} 回まで）',
          ),
          Slider(
            value: _steps,
            max: 20000,
            divisions: 40,
            onChanged: (v) => setState(() => _steps = v),
          ),
          Row(
            children: [
              Text('日付 $d'),
              const Spacer(),
              TextButton(
                onPressed: () => setState(() => _day++),
                child: const Text('次の日'),
              ),
            ],
          ),
          const Text(
            '※ 計算だけ（受け取り・保存はしない）。同じ日・同じ歩数なら何度見ても同じ結果',
            style: TextStyle(fontSize: 11),
          ),
          const SizedBox(height: 8),
          if (finds.isEmpty) const Text('探索なし（歩数が足りない・たまごだけ）'),
          for (final f in finds)
            Card(
              child: ListTile(
                leading: Text(
                  IslandCatalog.materialOrNull(f.materialId)?.icon ?? '🌼',
                  style: const TextStyle(fontSize: 28),
                ),
                title: Text(
                  !f.found
                      ? f.story
                      : '${IslandCatalog.area(f.areaId).name}：${name(f.explorerId)}が'
                            '${IslandCatalog.material(f.materialId).name}を ${f.count} こ'
                            '${f.rare ? '（めずらしい！）' : ''}',
                ),
                subtitle: f.event == null ? null : Text(f.event!),
              ),
            ),
        ],
      ),
    );
  }
}
