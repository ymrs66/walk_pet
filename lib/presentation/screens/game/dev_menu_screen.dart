import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/ad_config.dart';
import '../../../data/db/dev_sandbox.dart';
import '../../../domain/island/island.dart';
import '../../../domain/items/special_items.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/personality.dart';
import '../../../domain/pets/species.dart';
import '../../../domain/audio/audio_catalog.dart';
import '../../../domain/audio/music_catalog.dart';
import '../../providers/audio_providers.dart';
import '../../providers/ad_providers.dart';
import '../../providers/growth_providers.dart';
import '../../providers/hint_provider.dart';
import '../../providers/providers.dart';
import '../../widgets/pet2/day_background.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../help/help_screen.dart';
import '../island/island_explore_dev_screen.dart';
import 'asset_gallery_screen.dart';
import 'badge_collection_screen.dart';
import 'idle_dev_section.dart';
import 'pet_care_dev_section.dart';
import 'rest_dev_section.dart';
import 'satiety_dev_section.dart';
import '../../../domain/achievements/achievements.dart';

/// 開発メニュー（Phase 2a）。**デバッグビルドだけ**（正式公開版では開けない）。
///
/// - 育成を変える操作（仮想の歩数・段階・なかよし度・種族）は「開発用データ」のときだけ。
///   ふだんの保存データには触れない。ヘルスケア・Health Connect には書き込まない。
/// - 見た目の確認（時間帯・表情・素材の一覧・旧ホームとの比較）は、どちらでも使える（保存しない）。
class DevMenuScreen extends ConsumerWidget {
  const DevMenuScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!DevTools.enabled) {
      return const Scaffold(body: Center(child: Text('開発用の機能はありません')));
    }
    return ValueListenableBuilder<bool>(
      valueListenable: DevSandbox.active,
      builder: (context, sandbox, _) {
        final g = ref.watch(growthProvider);
        final actions = ref.read(gameActionsProvider);
        final store = ref.read(gameStoreProvider);
        final canEdit = sandbox && store.supportsGrowth;
        final species = SpeciesCatalog.byId(g.speciesId);
        return Scaffold(
          appBar: AppBar(title: const Text('開発メニュー')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: sandbox ? const Color(0xFFFFF1C9) : null,
                child: SwitchListTile(
                  title: const Text('開発用データで動かす'),
                  subtitle: Text(
                    sandbox
                        ? '開発用のファイル（dev_sandbox）で動いています。ふだんのデータは変わりません'
                        : 'ふだんのデータで動いています（育成を変える操作は使えません）',
                  ),
                  value: sandbox,
                  onChanged: (v) {
                    Navigator.of(context).popUntil((r) => r.isFirst);
                    DevSandbox.active.value = v;
                  },
                ),
              ),
              _Section('いまのパートナー'),
              Text(
                '${g.name}（${species.name}・${species.formName(g.stage, g.branch)}）\n'
                'エネルギー ${g.energy}　なかよし度 ${g.affinity}（♥${g.hearts}）　'
                '${g.branchPending ? '分岐を選べる' : ''}',
              ),
              _Section('仮想の歩数（育成エネルギーだけ。ヘルスケアには書き込まない）'),
              Wrap(
                spacing: 8,
                children: [
                  for (final n in const [1000, 3000, 10000, 100000])
                    FilledButton.tonal(
                      onPressed: canEdit ? () => actions.devAddEnergy(n) : null,
                      child: Text('+$n'),
                    ),
                ],
              ),
              ..._specialItemsSection(context, ref, canEdit),
              const _SoundSection(),
              _Section('食材を足す（ごはん・変身の演出を見る）'),
              Wrap(
                spacing: 8,
                children: [
                  for (final f in const [
                    ('kinomi', 'きのみ'),
                    ('ninjin', 'にんじん'),
                    ('osakana', 'おさかな'),
                    ('mystery_berry', '？の木の実'),
                  ])
                    FilledButton.tonal(
                      onPressed: canEdit
                          ? () => actions.devAddFood(f.$1)
                          : null,
                      child: Text('${f.$2} +1'),
                    ),
                ],
              ),
              _Section('段階を見る'),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final s in GrowthStage.values)
                    if (s.index < GrowthStage.adult.index)
                      OutlinedButton(
                        onPressed: canEdit
                            ? () => actions.devSetGrowth(s, null)
                            : null,
                        child: Text(species.formName(s, null)),
                      )
                    else
                      for (final b in species.branches)
                        OutlinedButton(
                          onPressed: canEdit
                              ? () => actions.devSetGrowth(s, b.id)
                              : null,
                          child: Text(
                            s == GrowthStage.light
                                ? '${species.formName(s, b.id)}（${b.name}）'
                                : species.formName(s, b.id),
                          ),
                        ),
                  OutlinedButton(
                    onPressed: canEdit
                        ? () async {
                            await actions.devSetGrowth(GrowthStage.child, null);
                            await actions.devAddEnergy(
                              GrowthConfig.current.adult -
                                  GrowthConfig.current.child,
                            );
                          }
                        : null,
                    child: const Text('分岐の直前（こども＋エネルギー十分）'),
                  ),
                ],
              ),
              _Section('なかよし度'),
              Wrap(
                spacing: 8,
                children: [
                  for (final a in Affinity.levels)
                    OutlinedButton(
                      onPressed: canEdit
                          ? () => actions.devSetAffinity(a)
                          : null,
                      child: Text('♥${Affinity.hearts(a)}（$a）'),
                    ),
                ],
              ),
              _PatSection(canEdit: canEdit),
              _Section('なかま管理（育成枠・島で自由に暮らす）'),
              PetCareDevSection(canEdit: canEdit),
              _Section('睡眠・寝起き・満腹のときの食べかた'),
              RestDevSection(canEdit: canEdit),
              _Section('満腹度・機嫌'),
              SatietyDevSection(canEdit: canEdit),
              _AchievementsDevSection(canEdit: canEdit),
              const IdleDevSection(),
              _Section('種族を替える（パートナー）'),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final s in SpeciesCatalog.all)
                    ChoiceChip(
                      label: Text(s.name),
                      selected: s.id == g.speciesId,
                      onSelected: canEdit
                          ? (_) => actions.devSetSpecies(s.id)
                          : null,
                    ),
                ],
              ),
              _Section('種族の解放（全 ${SpeciesCatalog.all.length} 種族）'),
              Text(
                [
                  for (final s in SpeciesCatalog.all)
                    '${s.released ? '公開' : '非公開'}・'
                        '${SpeciesCatalog.unlocked(s, ref.watch(islandProvider).unlocked) ? '解放ずみ' : '未解放'}　'
                        '${s.name}（${s.initial ? '最初から' : IslandCatalog.area(s.unlockArea).name}）'
                        '　${Personalities.of(s.id).label}・${IslandCatalog.abilities[s.id]?.name ?? '得意なし'}',
                ].join('\n'),
                key: const Key('dev-species-status'),
                style: const TextStyle(fontSize: 12),
              ),
              _Section('あしあと島（探索ポイント・エリア）'),
              Text(
                '探索ポイント ${ref.watch(islandProvider).points}　'
                '開いた場所 ${ref.watch(islandProvider).foundCount}／${IslandCatalog.areas.length}'
                '（開くと、しまのタブで霧が晴れる演出）',
                style: const TextStyle(fontSize: 12),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton(
                    onPressed: canEdit ? actions.devResetIsland : null,
                    child: const Text('最初の状態'),
                  ),
                  for (final n in const [10000, 50000, 200000])
                    FilledButton.tonal(
                      onPressed: canEdit
                          ? () => actions.devAddIslandPoints(n)
                          : null,
                      child: Text('+$n pt'),
                    ),
                  for (final a in IslandCatalog.areas.skip(1))
                    OutlinedButton(
                      onPressed: canEdit
                          ? () => actions.devUnlockArea(a.id)
                          : null,
                      child: Text(a.name),
                    ),
                  FilledButton.tonal(
                    onPressed: canEdit
                        ? () => actions.devUnlockArea(null)
                        : null,
                    child: const Text('ぜんぶ開く'),
                  ),
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const IslandExploreDevScreen(),
                      ),
                    ),
                    child: const Text('住人・探索結果を見る'),
                  ),
                ],
              ),
              _Section('島の探索・素材・住人（3-2〜3-4）'),
              const Text(
                '直近の日に歩いたことにして探索の結果を作る（ヘルスケア・歩数の記録には書かない）。'
                '今のエリア・住人を使う。受け取りは しま → 島のできごと',
                style: TextStyle(fontSize: 12),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final (days, steps) in const [
                    (1, 4000),
                    (3, 10000),
                    (7, 10000),
                  ])
                    FilledButton.tonal(
                      onPressed: canEdit
                          ? () => actions.devExploreDays(days, steps)
                          : null,
                      child: Text('$days日分 ${steps ~/ 2000}回/日'),
                    ),
                  FilledButton.tonal(
                    onPressed: canEdit
                        ? () => actions.devExploreDays(3, 10000, events: true)
                        : null,
                    child: const Text('交流イベントつき 3日分'),
                  ),
                  FilledButton.tonal(
                    key: const Key('dev-explore-always'),
                    onPressed: canEdit
                        ? () => actions.devExploreDays(1, 4000, always: true)
                        : null,
                    child: const Text('かならず見つかる 2回'),
                  ),
                  FilledButton.tonal(
                    key: const Key('dev-explore-gift'),
                    onPressed: canEdit
                        ? () => actions.devExploreDays(1, 2000, gifts: true)
                        : null,
                    child: const Text('特別な発見つき 1回'),
                  ),
                  OutlinedButton(
                    onPressed: canEdit ? actions.devClearIslandFinds : null,
                    child: const Text('できごとを消す'),
                  ),
                  for (final s in SpeciesCatalog.all)
                    OutlinedButton(
                      onPressed: canEdit
                          ? () => actions.devAddResident(s.id)
                          : null,
                      child: Text('住人+ ${s.name}'),
                    ),
                  FilledButton.tonal(
                    onPressed: canEdit
                        ? () async {
                            for (final m in IslandCatalog.materials) {
                              await actions.devAddIslandItem(m.id, 3);
                            }
                          }
                        : null,
                    child: const Text('素材を全種類 +3（図鑑にも登録）'),
                  ),
                ],
              ),
              _Section('表情（表示だけ・保存しない）'),
              Wrap(
                spacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('ふだん'),
                    selected: ref.watch(expressionOverrideProvider) == null,
                    onSelected: (_) =>
                        ref.read(expressionOverrideProvider.notifier).state =
                            null,
                  ),
                  for (final x in PetExpression.values)
                    ChoiceChip(
                      label: Text(x.name),
                      selected: ref.watch(expressionOverrideProvider) == x,
                      onSelected: (_) =>
                          ref.read(expressionOverrideProvider.notifier).state =
                              x,
                    ),
                ],
              ),
              _Section('時間帯（表示だけ）'),
              Wrap(
                spacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('端末の時刻'),
                    selected: ref.watch(dayPhaseOverrideProvider) == null,
                    onSelected: (_) =>
                        ref.read(dayPhaseOverrideProvider.notifier).state =
                            null,
                  ),
                  for (final p in DayPhase.values)
                    ChoiceChip(
                      label: Text(p.label),
                      selected: ref.watch(dayPhaseOverrideProvider) == p,
                      onSelected: (_) =>
                          ref.read(dayPhaseOverrideProvider.notifier).state = p,
                    ),
                ],
              ),
              _Section('画面'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('撮影用に、ホームの開発の印をかくす'),
                subtitle: const Text('目標と図鑑の数も、正式版と同じにします。アプリを終わらせて開き直すと戻ります'),
                value: ref.watch(hideDevMarksProvider),
                onChanged: (v) {
                  ref.read(hideDevMarksProvider.notifier).state = v;
                  Navigator.of(context).pop();
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('旧ホームで表示する（比較用）'),
                subtitle: const Text('データ・ルールは同じ。表示だけ旧ホームに戻す'),
                value: ref.watch(useOldHomeProvider),
                onChanged: (v) {
                  ref.read(useOldHomeProvider.notifier).state = v;
                  Navigator.of(context).pop();
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('素材の一覧'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AssetGalleryScreen()),
                ),
              ),
              ListTile(
                key: const Key('dev-help'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.help_outline),
                title: const Text('遊び方・ヘルプ'),
                onTap: () => openHelp(context),
              ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    key: const Key('dev-hints-reset'),
                    onPressed: () => ref.read(hintsProvider.notifier).reset(),
                    child: const Text('はじめてのヒントを もう一度出す'),
                  ),
                ],
              ),
              _Section('広告'),
              Text(
                '広告：${AdConfig.adsEnabled ? '有効' : '無効（この動作モードでは表示しない）'}　'
                'テスト広告：${AdConfig.useTestAds ? 'はい（テスト用 ID）' : 'いいえ（本番 ID）'}',
              ),
              Text(
                '今日の操作時間：${_mmss(ref.read(adUsageTrackerProvider).usage.playToday)}'
                '（全画面広告は 5 分から 1 回、20 分から 2 回目）',
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 24),
            ],
          ),
        );
      },
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 18, 0, 6),
    child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
  );
}

/// 特殊アイテム・ブースト（Phase 4d）。開発用データのときだけ変えられる
List<Widget> _specialItemsSection(
  BuildContext context,
  WidgetRef ref,
  bool canEdit,
) {
  final actions = ref.read(gameActionsProvider);
  final items = ref.watch(specialItemsProvider);
  final boosts = ref.watch(boostsProvider);
  final island = ref.watch(islandProvider);
  final g = ref.watch(growthProvider);
  return [
    _Section('特殊アイテム（どうぐ）'),
    Text(
      ref.watch(specialAdRewardsEnabledProvider)
          ? '動画でもらう（テスト広告）：使える → もちもの「どうぐ」のいちばん下'
          : '動画でもらう（テスト広告）：使えない（開発用データのときだけ）',
      key: const Key('dev-special-ad'),
      style: const TextStyle(fontSize: 12),
    ),
    Text(
      'エネルギー ${g.energy}　探索ポイント ${island.points}\n'
      '持っている：${items.isEmpty ? 'なし' : items.entries.map((e) => '${SpecialItems.byId(e.key)?.emoji ?? e.key}×${e.value}').join(' ')}\n'
      '効果：${boosts.isEmpty ? 'なし' : boosts.map((b) => '${b.item?.emoji ?? b.itemId} ${b.used}/${b.total}${b.ended ? '（終了・未通知）' : ''}${b.petId == null ? '' : ' pet=${b.petId}'} 開始${b.startDate}').join('\n　　')}',
      style: const TextStyle(fontSize: 12),
    ),
    const SizedBox(height: 6),
    Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        FilledButton.tonal(
          key: const Key('dev-items-all'),
          onPressed: canEdit
              ? () async {
                  for (final i in SpecialItems.all) {
                    await actions.devAddSpecialItem(i.id, 1);
                  }
                }
              : null,
          child: const Text('ぜんぶ +1'),
        ),
        for (final i in SpecialItems.all)
          OutlinedButton(
            onPressed: canEdit
                ? () => actions.devAddSpecialItem(i.id, 1)
                : null,
            child: Text('${i.emoji} +1'),
          ),
      ],
    ),
    const SizedBox(height: 6),
    Text(
      '歩いた扱いの仮想の歩数（今日の分。島の探索ポイント・ブーストもふつうと同じ道筋で動く。'
      'ヘルスケアには書かない）',
      style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
    ),
    Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final n in const [500, 1000, 3000])
          FilledButton.tonal(
            key: Key('dev-walk-$n'),
            onPressed: canEdit ? () => actions.devWalk(n) : null,
            child: Text('歩いた +$n'),
          ),
        OutlinedButton(
          onPressed: canEdit ? actions.devEndBoosts : null,
          child: const Text('効果を終わらせる'),
        ),
      ],
    ),
  ];
}

/// BGM・SE の確認（Phase 4c）。設定（オン・オフ・音量）はふだんの設定と同じ（育成データではない）
/// 性格・なでたときの反応（Phase 4e）。開発用データのときだけ動かせる
/// 達成記録（Phase 4f）：いまの状態・消して認定し直す
class _AchievementsDevSection extends ConsumerWidget {
  const _AchievementsDevSection({required this.canEdit});
  final bool canEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final done = ref.watch(achievementsProvider);
    final met = Achievements.metIds(ref.watch(achievementFactsProvider));
    final items = ref.watch(specialItemsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Section('ちいさな目標（達成記録）'),
        Text(
          '達成 ${done.length}/${ref.watch(shownAchievementsProvider).length}（全 ${Achievements.all.length}）　'
          'いまの条件で満たす ${met.length}\n'
          '達成：${done.map((r) => '${r.id}${r.reward == null ? '' : '→${r.reward}'}${r.seen ? '' : '（未通知）'}').join('、')}\n'
          'どうぐ：${items.entries.map((e) => '${e.key}×${e.value}').join('、')}',
          key: const Key('dev-achievements-status'),
          style: const TextStyle(fontSize: 12),
        ),
        OutlinedButton(
          key: const Key('dev-achievements-reset'),
          onPressed: canEdit
              ? () => ref.read(gameActionsProvider).devResetAchievements()
              : null,
          child: const Text('達成記録を消して認定し直す（ごほうびも もう一度）'),
        ),
        const Text(
          '長期の記録（いちばん長い連続日数を変える。下げても達成ずみは消えない）',
          style: TextStyle(fontSize: 11),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final n in const [0, 7, 14, 30, 50, 100])
              OutlinedButton(
                key: Key('dev-best-streak-$n'),
                onPressed: canEdit
                    ? () => ref.read(gameActionsProvider).devSetBestStreak(n)
                    : null,
                child: Text('最長 $n日'),
              ),
            FilledButton.tonal(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const BadgeCollectionScreen(),
                ),
              ),
              child: const Text('バッジ・称号を見る'),
            ),
          ],
        ),
      ],
    );
  }
}

class _PatSection extends ConsumerStatefulWidget {
  const _PatSection({required this.canEdit});
  final bool canEdit;

  @override
  ConsumerState<_PatSection> createState() => _PatSectionState();
}

class _PatSectionState extends ConsumerState<_PatSection> {
  PatOutcome? _last;
  final _log = <String>[];

  Future<void> _pat(int times) async {
    final actions = ref.read(gameActionsProvider);
    for (var i = 0; i < times; i++) {
      final o = await actions.pat();
      if (o == null || !mounted) return;
      setState(() {
        _last = o;
        _log.insert(
          0,
          '#${o.streak} ${o.reaction.name}'
          '${o.gained ? ' +1' : ''}${o.sulked ? ' −1' : ''}'
          '${o.recovered ? '（きげん回復）' : ''}「${o.line.split('\n').first}」',
        );
        if (_log.length > 6) _log.removeLast();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = ref.watch(growthProvider);
    final override = ref.watch(devPersonalityProvider);
    final p = override ?? Personalities.of(g.speciesId);
    final c = Closeness.of(g.affinity);
    final actions = ref.read(gameActionsProvider);
    final can = widget.canEdit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Section('性格・なでたときの反応'),
        Text(
          '性格：${p.label}${override == null ? '（種族のまま）' : '（上書き中）'}　'
          '段階：${c.label}　困るまで：${PatRules.tolerance(p, c)} 回\n'
          'きょう増えた：${g.touchesToday}/${GrowthConfig.current.touchDailyLimit}　'
          '続けてなでた：${g.patStreak}　'
          'きょう下がった：${g.sulkedToday ? 'あり' : 'なし'}\n'
          '最後になでた：${g.patAt ?? 'なし'}'
          '（${PatRules.calmAfter.inSeconds} 秒あけると機嫌がなおる）',
          style: const TextStyle(fontSize: 12),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            ChoiceChip(
              label: const Text('種族のまま'),
              selected: override == null,
              onSelected: (_) =>
                  ref.read(devPersonalityProvider.notifier).state = null,
            ),
            for (final x in Personality.values)
              ChoiceChip(
                key: Key('dev-personality-${x.name}'),
                label: Text(x.label),
                selected: override == x,
                onSelected: (_) =>
                    ref.read(devPersonalityProvider.notifier).state = x,
              ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            FilledButton.tonal(
              key: const Key('dev-pat-1'),
              onPressed: can ? () => _pat(1) : null,
              child: const Text('なでる'),
            ),
            FilledButton.tonal(
              key: const Key('dev-pat-5'),
              onPressed: can ? () => _pat(5) : null,
              child: const Text('続けて 5 回'),
            ),
            OutlinedButton(
              key: const Key('dev-calm'),
              onPressed: can ? () => actions.devCalmPet() : null,
              child: const Text('機嫌をもどす'),
            ),
          ],
        ),
        if (_last != null)
          Row(
            children: [
              PetSprite(
                speciesId: g.speciesId,
                stage: g.stage,
                branch: g.branch,
                expression: _last!.expression,
                size: 72,
                showBadge: false,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _log.join('\n'),
                  style: const TextStyle(fontSize: 11),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _SoundSection extends ConsumerStatefulWidget {
  const _SoundSection();

  @override
  ConsumerState<_SoundSection> createState() => _SoundSectionState();
}

class _SoundSectionState extends ConsumerState<_SoundSection> {
  @override
  Widget build(BuildContext context) {
    final audio = ref.watch(audioServiceProvider);
    final s = ref.watch(audioSettingsProvider);
    final c = ref.read(audioSettingsProvider.notifier);
    final songs = ref.watch(mainSongsProvider);
    Future<void> then(Future<void> f) async {
      await f;
      if (mounted) setState(() {});
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Section('BGM・効果音'),
        Text(
          '設定：BGM ${s.bgmOn ? 'オン' : 'オフ'} ${(s.bgmVolume * 100).round()}%　'
          '効果音 ${s.seOn ? 'オン' : 'オフ'} ${(s.seVolume * 100).round()}%\n'
          '保存：${c.bgmChosen ? 'BGM は自分で選んだ' : 'BGM は まだ選んでいない（初期値 オン）'}\n'
          'メインBGMの候補：${s.homeSong == null ? 'おまかせ' : '固定'} ${songs.join(' → ')}\n'
          '場面：${audio.scene?.name ?? 'なし'}　再生中：${audio.bgmPlaying ? audio.loadedBgm : 'なし'}'
          '${audio.suspendReasons.isEmpty ? '' : '（止めている理由：${audio.suspendReasons.join('・')}）'}\n'
          '音源：${audio.available.isEmpty ? '（まだ読んでいない／ない）' : audio.available.values.join(' ')}',
          style: const TextStyle(fontSize: 12),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            FilledButton.tonal(
              onPressed: () =>
                  then(c.update(s.copyWith(bgmOn: !s.bgmOn, seOn: !s.bgmOn))),
              child: Text(s.bgmOn ? 'BGM・SE をオフ' : 'BGM・SE をオン'),
            ),
            OutlinedButton(
              key: const Key('dev-bgm-initial'),
              onPressed: () => then(c.previewInitial()),
              child: const Text('はじめて起動した人の設定で聞く（保存しない）'),
            ),
            for (final song in MusicCatalog.songs)
              if (audio.available.containsKey(song.id))
                OutlinedButton(
                  onPressed: () =>
                      then(audio.setScene(BgmTrack.home, prefer: [song.id])),
                  child: Text('試聴：${song.title}'),
                ),
            OutlinedButton(
              onPressed: () =>
                  then(audio.setScene(BgmTrack.home, prefer: songs)),
              child: const Text('いまの設定の曲にもどす'),
            ),
            OutlinedButton(
              onPressed: () => then(audio.jingle()),
              child: const Text('ジングル'),
            ),
            OutlinedButton(
              onPressed: () => then(audio.setScene(null)),
              child: const Text('BGM を止める'),
            ),
            OutlinedButton(
              onPressed: () => then(audio.suspend('ad')),
              child: const Text('広告の表示中にする'),
            ),
            OutlinedButton(
              onPressed: () => then(audio.resume('ad')),
              child: const Text('広告が閉じた'),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final se in SoundEffect.values)
              OutlinedButton(
                onPressed: () => then(audio.play(se)),
                child: Text(se.file),
              ),
          ],
        ),
      ],
    );
  }
}

String _mmss(Duration d) => '${d.inMinutes} 分 ${d.inSeconds % 60} 秒';
