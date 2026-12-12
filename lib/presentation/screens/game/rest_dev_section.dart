import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/clock.dart';
import '../../../data/models/food.dart';
import '../../../domain/pets/appetite.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/personality.dart';
import '../../../domain/pets/satiety.dart';
import '../../../domain/pets/sleep.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';

/// 開発メニュー：睡眠・寝起きと、満腹のときの食べかた（Phase 4o）。
/// 変えられるのは開発用データのときだけ（ふだんのデータでは見るだけ）
class RestDevSection extends ConsumerStatefulWidget {
  const RestDevSection({super.key, required this.canEdit});
  final bool canEdit;

  @override
  ConsumerState<RestDevSection> createState() => _RestDevSectionState();
}

class _RestDevSectionState extends ConsumerState<RestDevSection> {
  final _log = <String>[];

  void _add(String s) => setState(() {
    _log.insert(0, s);
    if (_log.length > 6) _log.removeLast();
  });

  Future<void> _pat() async {
    final g = ref.read(growthProvider);
    final asleep = ref.read(petStatusProvider(g.id)).rest == PetRest.sleeping;
    final o = await ref.read(gameActionsProvider).pat(null, asleep);
    if (o == null || !mounted) return;
    _add('なでる：${o.reaction.name}${o.sulked ? ' −1' : ''}「${o.line}」');
  }

  Future<void> _feed(Food f) async {
    final actions = ref.read(gameActionsProvider);
    await actions.devAddFood(f.id);
    final r = await actions.offerFood(f.id);
    if (!mounted) return;
    final s = ref.read(petStatusProvider(ref.read(growthProvider).id));
    _add(
      '${f.name}：${r.status.name}'
      '${r.refused ? ' 段階 ${r.step}「${r.line}」' : ''}　満腹度 ${s.satiety}',
    );
  }

  static String _hour(double h) =>
      '${h.floor()}:${((h % 1) * 60).round().toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final g = ref.watch(growthProvider);
    final status = ref.watch(petStatusProvider(g.id));
    final fixed = ref.watch(restOverrideProvider);
    final h = SleepHabits.of(g.speciesId);
    final a = Appetite.of(g.speciesId);
    final now = AppClock.now();
    final p =
        ref.watch(devPersonalityActiveProvider) ??
        Personalities.of(g.speciesId);
    final left = Appetite.left(g, now);
    final can = widget.canEdit;
    final actions = ref.read(gameActionsProvider);
    const small = TextStyle(fontSize: 12);
    // きょうの 24 時間の予定（相手をしていないとき）
    final day = [
      for (var i = 0; i < 24; i++)
        switch (SleepRules.scheduled(
          g.id,
          h,
          DateTime(now.year, now.month, now.day, i, 10),
        )) {
          PetRest.sleeping => '■',
          PetRest.sleepy => '△',
          _ => '・',
        },
    ].join();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${g.name}：${status.rest.label}${fixed == null ? '' : '（固定中）'}　'
          '${status.mood.emoji} ${status.mood.label}',
          key: const Key('dev-rest-status'),
        ),
        Text(
          '${SpeciesCatalog.byId(g.speciesId).name}：'
          '${_hour(h.from)}〜${_hour(h.to)} に ${h.chance}%'
          '${h.nocturnal ? '（夜に元気）' : ''}　'
          'おひるね ${h.napFrom}〜${h.napTo}時 1 時間ごと ${h.napChance}%\n'
          '${p.label}：${WakeStyle.of(p).taps + h.extraTaps} 回で起きる　'
          '不機嫌 ${WakeStyle.of(p).grumpyChance}%\n'
          'きょうの予定（0〜23時。■ねる △ねむい）：$day\n'
          '起こした：${g.wokeAt?.toLocal() ?? 'なし'}\n'
          '相手をした：${g.awakeAt?.toLocal() ?? 'なし'}',
          style: small,
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final r in [null, ...PetRest.values])
              ChoiceChip(
                key: Key('dev-rest-${r?.name ?? 'auto'}'),
                label: Text(r?.label ?? '自動'),
                selected: fixed == r,
                onSelected: can
                    ? (_) => ref.read(restOverrideProvider.notifier).state = r
                    : null,
              ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            FilledButton.tonal(
              key: const Key('dev-rest-pat'),
              onPressed: can ? _pat : null,
              child: const Text('なでる'),
            ),
            FilledButton.tonal(
              onPressed: can
                  ? () => actions.devPassTime(SleepRules.longAway)
                  : null,
              child: Text('${SleepRules.longAway.inHours}時間 相手をしていない'),
            ),
            OutlinedButton(
              key: const Key('dev-rest-clear'),
              onPressed: can
                  ? () {
                      ref.read(restOverrideProvider.notifier).state = null;
                      actions.devRest();
                    }
                  : null,
              child: const Text('起きていた記録・満腹の記録を消す'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '満腹：${a.refuseFrom} 以上で断る（おまけ ${a.extra} 回）　'
          '出された回数 ${g.fullTries}（有効 ${Appetite.tries(g, now)}）　'
          '${left == null ? '休んでいない' : 'あと ${left.inMinutes} 分 食べない'}\n'
          '解除：${Appetite.restFor.inMinutes} 分 または 満腹度 ${Appetite.restUntil} 以下',
          key: const Key('dev-appetite-status'),
          style: small,
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            OutlinedButton(
              key: const Key('dev-appetite-full'),
              onPressed: can ? () => actions.devSetSatiety(Satiety.max) : null,
              child: const Text('満腹にする'),
            ),
            for (final f in allFoods)
              if (f.kind == FoodKind.normal)
                FilledButton.tonal(
                  key: Key('dev-appetite-feed-${f.id}'),
                  onPressed: can ? () => _feed(f) : null,
                  child: Text('${f.name}を出す'),
                ),
            FilledButton.tonal(
              key: const Key('dev-appetite-pass'),
              onPressed: can
                  ? () => actions.devPassTime(Appetite.restFor)
                  : null,
              child: Text('${Appetite.restFor.inMinutes}分たつ（解除）'),
            ),
          ],
        ),
        if (g.stage == GrowthStage.egg)
          const Text('たまごは 眠らない・断らない', style: small),
        Text(_log.join('\n'), key: const Key('dev-rest-log'), style: small),
      ],
    );
  }
}
