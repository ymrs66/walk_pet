import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/clock.dart';
import '../../../data/db/dev_sandbox.dart';
import '../../../domain/pets/idle_talk.dart';
import '../../../domain/pets/personality.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../widgets/pet2/day_background.dart';
import '../../../domain/pets/face_whim.dart';
import '../../../domain/pets/home_life.dart';
import '../../widgets/pet2/home_stage.dart';
import 'idle_behavior.dart';
import 'profile_screen.dart';

/// 開発メニュー：自発的なふるまい（Phase 4g）・プロフィール（Phase 4h）。
///
/// どれも**保存データを変えない**（見るだけ・ホームに合図を送るだけ）。
/// セリフの一覧は、性格・なかよし度・時間帯を選んで、いまの住人・受け取った探索の結果で作る。
class IdleDevSection extends ConsumerStatefulWidget {
  const IdleDevSection({super.key});

  @override
  ConsumerState<IdleDevSection> createState() => _IdleDevSectionState();
}

class _IdleDevSectionState extends ConsumerState<IdleDevSection> {
  Personality? _p;
  Closeness _c = Closeness.warming;
  IdleTime? _t;
  IdleTopic? _topic;
  bool _egg = false;
  bool _sleeping = false;
  bool _longAway = false;

  void _request(IdleTopic? topic) {
    ref
        .read(idleDevRequestProvider.notifier)
        .update((r) => IdleDevRequest((r?.seq ?? 0) + 1, topic));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            'ホームに もどると すぐ ${topic == null ? 'おまかせ' : topic.name} をします',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final g = ref.watch(growthProvider);
    final p = _p ?? Personalities.of(g.speciesId);
    final phase = DayPhaseX.of(AppClock.now());
    final t = _t ?? IdleTime.values[phase.index];
    final real = idleContextFrom(
      pet: g,
      pets: ref.watch(petsProvider),
      finds: ref.watch(islandFindsProvider),
      island: ref.watch(islandProvider),
      islandItems: ref.watch(islandItemsProvider),
      phase: DayPhase.values[t.index],
      sleeping: _sleeping,
      away: _longAway ? IdleRules.longAway : IdleRules.greetAfter,
    );
    final c = IdleContext(
      speciesId: g.speciesId,
      personality: p,
      closeness: _c,
      time: t,
      egg: _egg,
      sleeping: _sleeping,
      favoriteFood: real.favoriteFood,
      residents: real.residents,
      finds: real.finds,
      hasUnexplored: real.hasUnexplored,
      nearArea: real.nearArea,
      nearGrowth: real.nearGrowth,
      snack: real.snack,
      bestPartner: real.bestPartner,
      away: real.away,
    );
    final last = ref.watch(idleLastBeatProvider);
    final topics = [
      ...IdleTalk.topics(c),
      if (!_egg && !_sleeping) IdleTopic.greet,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(0, 18, 0, 6),
          child: Text(
            '自発的なふるまい・プロフィール',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        Text(
          '間隔 ${IdleRules.minGap.inSeconds}〜${IdleRules.maxGap.inSeconds} 秒'
          '（操作の後 ${IdleRules.quietAfterUser.inSeconds} 秒は しない）\n'
          '最後：${last == null ? 'まだ' : '${last.topic.name}/${last.motion.name}「${last.line}」'}\n'
          '住人 ${real.residents.length}　受け取った探索 ${real.finds.length}　'
          '未開のエリア ${real.hasUnexplored ? 'あり' : 'なし'}',
          key: const Key('dev-idle-status'),
          style: const TextStyle(fontSize: 12),
        ),
        const Text('ホームの暮らし（Phase 6-6。ホームにもどると すぐ）'),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final (label, what) in <(String, Object)>[
              ('遊びに来る', 'visit'),
              ('雲', 'cloud'),
              for (final c in Critter.values) (c.name, c),
              for (final p in VisitPlay.values) ('来る:${p.name}', p),
              for (final m in HomeMove.values) (m.name, m),
              for (final x in PetGesture.values) (x.name, x),
              for (final x in FaceWhim.values)
                if (x != FaceWhim.stay) ('顔:${x.name}', x),
            ])
              ActionChip(
                key: Key('dev-life-$label'),
                visualDensity: VisualDensity.compact,
                label: Text(label, style: const TextStyle(fontSize: 11)),
                onPressed: () => ref
                    .read(homeLifeDevProvider.notifier)
                    .update((r) => HomeLifeDevRequest((r?.seq ?? 0) + 1, what)),
              ),
          ],
        ),
        SwitchListTile(
          key: const Key('dev-idle-fast'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('間隔を短くする（5〜10 秒）'),
          value: ref.watch(idleFastProvider),
          onChanged: (v) => ref.read(idleFastProvider.notifier).state = v,
        ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            FilledButton.tonal(
              key: const Key('dev-idle-now'),
              onPressed: () => _request(_topic),
              child: Text('すぐにふるまう（${_topic?.name ?? 'おまかせ'}）'),
            ),
            DropdownButton<IdleTopic?>(
              key: const Key('dev-idle-topic'),
              value: _topic,
              items: [
                const DropdownMenuItem(value: null, child: Text('おまかせ')),
                for (final x in IdleTopic.values)
                  DropdownMenuItem(value: x, child: Text(x.name)),
              ],
              onChanged: (v) => setState(() => _topic = v),
            ),
          ],
        ),
        const SizedBox(height: 6),
        const Text('セリフの見本（保存データは変えない）', style: TextStyle(fontSize: 12)),
        Wrap(
          spacing: 4,
          runSpacing: 2,
          children: [
            for (final x in Personality.values)
              ChoiceChip(
                key: Key('dev-idle-p-${x.name}'),
                label: Text(x.label, style: const TextStyle(fontSize: 11)),
                selected: p == x,
                onSelected: (_) => setState(() => _p = x),
              ),
          ],
        ),
        Wrap(
          spacing: 4,
          runSpacing: 2,
          children: [
            for (final x in Closeness.values)
              ChoiceChip(
                key: Key('dev-idle-c-${x.name}'),
                label: Text(x.label, style: const TextStyle(fontSize: 11)),
                selected: _c == x,
                onSelected: (_) => setState(() => _c = x),
              ),
            for (final x in IdleTime.values)
              ChoiceChip(
                key: Key('dev-idle-t-${x.name}'),
                label: Text(
                  DayPhase.values[x.index].label,
                  style: const TextStyle(fontSize: 11),
                ),
                selected: t == x,
                onSelected: (_) => setState(() => _t = x),
              ),
          ],
        ),
        Wrap(
          spacing: 4,
          children: [
            FilterChip(
              label: const Text('たまご', style: TextStyle(fontSize: 11)),
              selected: _egg,
              onSelected: (v) => setState(() => _egg = v),
            ),
            FilterChip(
              label: const Text('ねている', style: TextStyle(fontSize: 11)),
              selected: _sleeping,
              onSelected: (v) => setState(() => _sleeping = v),
            ),
            FilterChip(
              label: const Text('3 日ぶり', style: TextStyle(fontSize: 11)),
              selected: _longAway,
              onSelected: (v) => setState(() => _longAway = v),
            ),
          ],
        ),
        Container(
          key: const Key('dev-idle-lines'),
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: const Color(0xFFF4F8EE),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            [
              for (final x in topics)
                '${x.name}：${IdleTalk.lines(c, x).take(4).join(' / ')}',
            ].join('\n'),
            style: const TextStyle(fontSize: 11, height: 1.4),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            OutlinedButton(
              key: const Key('dev-profile-partner'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      ProfileScreen(speciesId: g.speciesId, petId: g.id),
                ),
              ),
              child: const Text('パートナーのプロフィール'),
            ),
            for (final s in SpeciesCatalog.all)
              OutlinedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ProfileScreen(speciesId: s.id),
                  ),
                ),
                child: Text('図鑑：${s.name}'),
              ),
          ],
        ),
        SwitchListTile(
          key: const Key('dev-profile-reveal'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('図鑑・プロフィールで未発見も見せる（開発用データだけ）'),
          value: ref.watch(revealAllProvider),
          onChanged: DevSandbox.active.value
              ? (v) => ref.read(revealSwitchProvider.notifier).state = v
              : null,
        ),
      ],
    );
  }
}
