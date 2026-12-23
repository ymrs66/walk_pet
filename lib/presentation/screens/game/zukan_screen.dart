import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/build_flags.dart';
import '../../../data/db/dev_sandbox.dart';
import '../../../domain/island/island.dart';
import '../../../domain/items/special_items.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/profile.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../widgets/big_text.dart';
import '../../widgets/fit_tab.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../island/material_detail.dart';
import 'collection_view.dart';
import 'egg_select_screen.dart';
import 'profile_screen.dart';

/// 図鑑（Phase 2b）：種族・段階・分岐の発見の記録と、ゆめのすがた（一時変身）。
class ZukanScreen extends ConsumerWidget {
  const ZukanScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(discoveriesProvider);
    final reveal = ref.watch(revealAllProvider);
    // 公開する種族だけ（SpeciesDef.released）。開発中の確認では 11 種族すべて
    final list = SpeciesCatalog.available(
      includeCandidates:
          DevTools.showCandidates && !ref.watch(hideDevMarksProvider),
    );
    final foundCount = list
        .where((s) => found.contains(DiscoveryKey.species(s.id)))
        .length;
    // 大きい文字では、ます目を少し縦に長くする（はみ出さないように）
    final tall =
        1 +
        (MediaQuery.textScalerOf(context).scale(10) / 10 - 1).clamp(0, 2) *
            0.25;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('図鑑'),
          // Ver.2.1：いきもの・島の物・思い出の 3 つに分けた
          bottom: const TabBar(
            labelPadding: EdgeInsets.symmetric(horizontal: 4),
            tabs: [
              FitTab('いきもの', key: Key('zukan-tab-pets')),
              FitTab('素材・どうぐ', key: Key('zukan-tab-items')),
              FitTab('思い出', key: Key('zukan-tab-memories')),
            ],
          ),
          actions: [
            // 開発用データだけ（本番ビルドでは、この部品ごと取り除かれる）
            if (BuildFlags.devTools &&
                DevSandbox.active.value &&
                !ref.watch(hideDevMarksProvider))
              Row(
                children: [
                  const Text('全部見る', style: TextStyle(fontSize: 12)),
                  Switch(
                    key: const Key('zukan-reveal-all'),
                    value: reveal,
                    onChanged: (v) =>
                        ref.read(revealSwitchProvider.notifier).state = v,
                  ),
                ],
              ),
          ],
        ),
        body: TabBarView(
          children: [
            CustomScrollView(
              key: const PageStorageKey('zukan-pets'),
              slivers: [
                // 数は、ほかのタブと同じく見出しに出す（題名に出すと、思い出の数に見えるため）
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Text(
                      'いきもの  $foundCount / ${list.length}',
                      key: const Key('zukan-pets-count'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.all(12),
                  sliver: SliverGrid.count(
                    crossAxisCount: 3,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.8 / tall,
                    children: [
                      for (final s in list)
                        _SpeciesCard(
                          species: s,
                          known:
                              reveal ||
                              found.contains(DiscoveryKey.species(s.id)),
                          // 見たことのある、いちばん先の段階（こどもまで）。まだ見ていない姿は出さない
                          stage: reveal
                              ? GrowthStage.child
                              : [
                                  GrowthStage.child,
                                  GrowthStage.baby,
                                ].firstWhere(
                                  (g) => found.contains(
                                    DiscoveryKey.stage(s.id, g, null),
                                  ),
                                  orElse: () => GrowthStage.egg,
                                ),
                        ),
                    ],
                  ),
                ),
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(
                      'ゆめのすがた（ふしぎな食材での一時的な変身）',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    child: Row(
                      children: [
                        for (final f in DreamForm.all)
                          Expanded(
                            child: Column(
                              children: [
                                PetSprite(
                                  speciesId: 'sanpodori',
                                  stage: GrowthStage.child,
                                  branch: null,
                                  form: f.id,
                                  size: 90,
                                  silhouette:
                                      !reveal &&
                                      !found.contains(DiscoveryKey.form(f.id)),
                                ),
                                Text(
                                  reveal ||
                                          found.contains(
                                            DiscoveryKey.form(f.id),
                                          )
                                      ? f.name
                                      : '？？？',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                if (found.contains(DiscoveryKey.form(f.id)))
                                  const Text(
                                    '変身できた！',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: Color(0xFF6A9F3C),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            CustomScrollView(
              key: const PageStorageKey('zukan-items'),
              slivers: [
                // 島の素材（Phase 3-3）：受け取ったときに登録。まだの素材は「？」
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(
                      '島の素材  ${IslandCatalog.materials.where((m) => found.contains(IslandCatalog.discoveryKey(m.id))).length}'
                      ' / ${IslandCatalog.materials.length}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  sliver: _ItemGrid(
                    children: [
                      for (final m in IslandCatalog.materials)
                        _ItemCell(
                          key: Key('zukan-${m.id}'),
                          icon: m.icon,
                          name: m.name,
                          known:
                              reveal ||
                              found.contains(IslandCatalog.discoveryKey(m.id)),
                          onOpen: () => showMaterialDetail(context, m),
                        ),
                    ],
                  ),
                ),
                // 特別などうぐ（Phase 6-3b）：手に入れたときに登録
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      '特別などうぐ  ${SpecialItems.all.where((i) => found.contains(SpecialItems.discoveryKey(i.id))).length}'
                      ' / ${SpecialItems.all.length}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  sliver: _ItemGrid(
                    children: [
                      for (final i in SpecialItems.all)
                        _ItemCell(
                          key: Key('zukan-special-${i.id}'),
                          icon: i.emoji,
                          name: i.name,
                          known:
                              reveal ||
                              found.contains(SpecialItems.discoveryKey(i.id)),
                          onOpen: () => showSpecialItemDetail(context, i),
                        ),
                    ],
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
            const CollectionView(),
          ],
        ),
      ),
    );
  }
}

class _SpeciesCard extends StatelessWidget {
  const _SpeciesCard({
    required this.species,
    required this.known,
    required this.stage,
  });
  final SpeciesDef species;
  final bool known;
  final GrowthStage stage;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(16),
    onTap: known
        ? () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SpeciesDetailScreen(species: species),
            ),
          )
        : null,
    child: Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade300),
      ),
      padding: const EdgeInsets.all(6),
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) => PetSprite(
                speciesId: species.id,
                // 未発見はこどもの影だけ（何が出るかのヒント）
                stage: known ? stage : GrowthStage.child,
                branch: null,
                size: c.maxHeight,
                silhouette: !known,
                showBadge: false,
              ),
            ),
          ),
          Text(
            known ? species.name : '？？？',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          if (!species.released)
            const PreparingBadge(small: true, label: '開発中のみ'),
        ],
      ),
    ),
  );
}

/// 種族のくわしい図鑑：段階・分岐・説明・育てた子
class SpeciesDetailScreen extends ConsumerWidget {
  const SpeciesDetailScreen({super.key, required this.species});
  final SpeciesDef species;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(discoveriesProvider);
    final reveal = ref.watch(revealAllProvider);
    final mine = ref
        .watch(petsProvider)
        .where((p) => p.speciesId == species.id)
        .toList();
    final entries = <(GrowthStage, String?)>[
      (GrowthStage.egg, null),
      (GrowthStage.baby, null),
      (GrowthStage.child, null),
      for (final b in species.branches) (GrowthStage.adult, b.id),
      for (final b in species.branches) (GrowthStage.light, b.id),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(species.name)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SizedBox(height: 4),
          Wrap(
            spacing: 10,
            runSpacing: 12,
            children: [
              for (final (stage, branch) in entries)
                _StageTile(
                  species: species,
                  stage: stage,
                  branch: branch,
                  known:
                      reveal ||
                      found.contains(
                        DiscoveryKey.stage(species.id, stage, branch),
                      ),
                ),
            ],
          ),
          // プロフィール（Phase 4h：種族の情報。見つけていない種族・エリアは ？？？）
          const SizedBox(height: 20),
          const Text('プロフィール', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          ProfileDetails(
            profile: SpeciesProfile.of(species.id),
            reveal: ref.watch(profileRevealProvider),
          ),
          if (mine.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text('育てた子', style: TextStyle(fontWeight: FontWeight.w700)),
            for (final p in mine)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: PetSprite(
                  speciesId: p.speciesId,
                  stage: p.stage,
                  branch: p.branch,
                  size: 44,
                  showBadge: false,
                ),
                title: Text(p.name),
                subtitle: Text(stageLabel(p)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (p.isPartner) const Text('👣 おさんぽ中'),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        ProfileScreen(speciesId: p.speciesId, petId: p.id),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _StageTile extends StatelessWidget {
  const _StageTile({
    required this.species,
    required this.stage,
    required this.branch,
    required this.known,
  });
  final SpeciesDef species;
  final GrowthStage stage;
  final String? branch;
  final bool known;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 100,
    child: Column(
      children: [
        Container(
          decoration: BoxDecoration(
            color: const Color(0xFFF4F8EE),
            borderRadius: BorderRadius.circular(12),
          ),
          // 未発見の段階は「？」だけ（ほかの段階の絵の影で、すがたを先に見せない）
          child: known
              ? PetSprite(
                  speciesId: species.id,
                  stage: stage,
                  branch: branch,
                  size: 96,
                )
              : SizedBox(
                  width: 96,
                  height: 96,
                  child: Center(
                    child: Text(
                      '？',
                      style: TextStyle(
                        fontSize: 40,
                        color: Colors.grey.shade400,
                      ),
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 4),
        Text(
          known ? species.formName(stage, branch) : '？？？',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12),
        ),
      ],
    ),
  );
}

/// 素材・どうぐのます目。ふつうの文字では 4 列。文字が大きいときは列を減らし、
/// 名前の長さに合わせて縦にのばす（名前が途中で切れないように）
class _ItemGrid extends StatelessWidget {
  const _ItemGrid({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (!isBigText(context)) {
      return SliverGrid.count(
        crossAxisCount: 4,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
        childAspectRatio: 0.9,
        children: children,
      );
    }
    final n = MediaQuery.textScalerOf(context).scale(10) >= 15 ? 2 : 3;
    return SliverToBoxAdapter(
      child: LayoutBuilder(
        builder: (context, c) => Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final w in children)
              SizedBox(width: (c.maxWidth - 6 * (n - 1)) / n, child: w),
          ],
        ),
      ),
    );
  }
}

/// 島の素材・どうぐの 1 マス（まだの物は「？」。名前・絵は出さない）
class _ItemCell extends StatelessWidget {
  const _ItemCell({
    super.key,
    required this.icon,
    required this.name,
    required this.known,
    required this.onOpen,
  });
  final String icon;
  final String name;
  final bool known;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(10),
    onTap: known ? onOpen : null,
    child: Container(
      decoration: BoxDecoration(
        color: known ? const Color(0xFFFFFBEF) : Colors.grey.shade200,
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.all(4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(known ? icon : '？', style: const TextStyle(fontSize: 26)),
          Text(
            known ? name : '？？？',
            maxLines: linesFor(context, 2),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10),
          ),
        ],
      ),
    ),
  );
}
