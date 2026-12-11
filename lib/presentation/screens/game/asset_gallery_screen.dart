import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/species.dart';
import '../../widgets/pet2/pet_sprite.dart';

/// 開発用：素材の一覧（Phase 2a）。種族 × 段階 × 分岐を 48・128・200 の大きさで並べ、
/// 画像がそろっているか（ちょうど・表情だけ代わり・別の段階で代わり・なし）を見る。
class AssetGalleryScreen extends ConsumerStatefulWidget {
  const AssetGalleryScreen({super.key});

  @override
  ConsumerState<AssetGalleryScreen> createState() => _AssetGalleryScreenState();
}

class _AssetGalleryScreenState extends ConsumerState<AssetGalleryScreen> {
  String _species = SpeciesCatalog.all.first.id;
  PetExpression _expression = PetExpression.normal;
  bool _dark = false;

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(petAssetCatalogProvider).valueOrNull;
    final s = SpeciesCatalog.byId(_species);
    final rows = <(GrowthStage, String?)>[
      (GrowthStage.egg, null),
      (GrowthStage.baby, null),
      (GrowthStage.child, null),
      for (final b in s.branches) (GrowthStage.adult, b.id),
      for (final b in s.branches) (GrowthStage.light, b.id),
    ];
    final exact = catalog == null
        ? 0
        : catalog.entries.where((e) => e.species == _species).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('素材の一覧'),
        actions: [
          IconButton(
            tooltip: '背景',
            icon: Icon(_dark ? Icons.dark_mode : Icons.light_mode),
            onPressed: () => setState(() => _dark = !_dark),
          ),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final sp in SpeciesCatalog.all)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: ChoiceChip(
                      label: Text(sp.name),
                      selected: sp.id == _species,
                      onSelected: (_) => setState(() => _species = sp.id),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final x in PetExpression.values)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: ChoiceChip(
                      label: Text(x.name),
                      selected: x == _expression,
                      onSelected: (_) => setState(() => _expression = x),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              '${s.name}：画像 $exact 枚（manifest.json）。'
              '印：○ちょうど ／ △表情は normal で代用 ／ ▲別の段階で代用（準備中）／ ×なし（図形・絵文字）',
              style: const TextStyle(fontSize: 11),
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final (stage, branch) in rows)
                  _Row(
                    species: s,
                    stage: stage,
                    branch: branch,
                    expression: _expression,
                    image: catalog?.resolve(s.id, stage, branch, _expression),
                    dark: _dark,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.species,
    required this.stage,
    required this.branch,
    required this.expression,
    required this.image,
    required this.dark,
  });
  final SpeciesDef species;
  final GrowthStage stage;
  final String? branch;
  final PetExpression expression;
  final PetImage? image;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final m = image?.match ?? PetImageMatch.none;
    final mark = switch (m) {
      PetImageMatch.exact => '○',
      PetImageMatch.otherExpression => '△',
      PetImageMatch.substitute => '▲',
      PetImageMatch.none => '×',
    };
    return Container(
      color: dark ? const Color(0xFF2B3158) : const Color(0xFFF4F8EE),
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$mark ${species.formName(stage, branch)}　'
            '${PetAssetCatalog.fileName(species.id, stage, branch, expression)}'
            '${image?.path != null && m != PetImageMatch.exact ? '\n　→ ${image!.path!.split('/').last}' : ''}',
            style: TextStyle(
              fontSize: 11,
              color: dark ? Colors.white : Colors.black87,
            ),
          ),
          const SizedBox(height: 4),
          // 実際の大きさで見るため縮めない（狭い画面では横にスクロール）
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final size in const [48.0, 128.0, 200.0])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Colors.red.withValues(alpha: 0.3),
                        ),
                      ),
                      child: PetSprite(
                        speciesId: species.id,
                        stage: stage,
                        branch: branch,
                        expression: expression,
                        size: size,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
