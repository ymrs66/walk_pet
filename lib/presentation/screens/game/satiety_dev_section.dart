import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/food.dart';
import '../../../domain/pets/food_taste.dart';
import '../../../domain/pets/mood.dart';
import '../../../domain/pets/satiety.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/pet2/pet_status.dart';

/// 開発メニュー：満腹度・機嫌（Phase 4m）。開発用データのときだけ変えられる
class SatietyDevSection extends ConsumerStatefulWidget {
  const SatietyDevSection({super.key, required this.canEdit});
  final bool canEdit;

  @override
  ConsumerState<SatietyDevSection> createState() => _SatietyDevSectionState();
}

class _SatietyDevSectionState extends ConsumerState<SatietyDevSection> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final actions = ref.read(gameActionsProvider);
    final pets = ref.watch(petsProvider);
    final g = ref.watch(growthProvider);
    final status = ref.watch(petStatusProvider(g.id));
    final can = widget.canEdit;
    const small = TextStyle(fontSize: 12);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${g.name}：満腹度 ${status.satiety}　${status.mood.emoji} ${status.mood.label}',
          key: const Key('dev-satiety-status'),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final v in const [0, 25, 50, 75, 100])
              OutlinedButton(
                key: Key('dev-satiety-$v'),
                onPressed: can ? () => actions.devSetSatiety(v) : null,
                child: Text('満腹度 $v'),
              ),
          ],
        ),
        Slider(
          key: const Key('dev-satiety-slider'),
          max: Satiety.max.toDouble(),
          divisions: Satiety.max,
          value: _drag ?? status.satiety.toDouble(),
          label: '${(_drag ?? status.satiety).round()}',
          onChanged: can ? (v) => setState(() => _drag = v) : null,
          onChangeEnd: (v) async {
            await actions.devSetSatiety(v.round());
            if (mounted) setState(() => _drag = null);
          },
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final h in const [1, 6, 24])
              FilledButton.tonal(
                key: Key('dev-pass-$h'),
                onPressed: can
                    ? () => actions.devPassTime(Duration(hours: h))
                    : null,
                child: Text('$h時間たつ'),
              ),
          ],
        ),
        const Text('機嫌を固定する（表示だけ・保存しない）', style: small),
        Wrap(
          spacing: 6,
          children: [
            for (final m in [null, ...PetMood.values])
              ChoiceChip(
                key: Key('dev-mood-${m?.name ?? 'auto'}'),
                label: Text(m == null ? '自動' : '${m.emoji} ${m.label}'),
                selected: ref.watch(moodOverrideProvider) == m,
                onSelected: can
                    ? (_) => ref.read(moodOverrideProvider.notifier).state = m
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          [
            '${SpeciesCatalog.byId(g.speciesId).name}の回復量：',
            for (final f in allFoods)
              '${f.name} +${Satiety.foodGain(g.speciesId, f.id)}'
                  '（${FoodTastes.of(g.speciesId, f.id).label.isEmpty ? 'ふつう' : FoodTastes.of(g.speciesId, f.id).label}）',
          ].join('　'),
          key: const Key('dev-satiety-foods'),
          style: small,
        ),
        for (final p in pets)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${p.name}${p.isPartner ? '（パートナー）' : ''}'),
            subtitle: Consumer(
              builder: (_, ref, _) {
                final s = ref.watch(petStatusProvider(p.id));
                return Text('満腹度 ${s.satiety}　${s.mood.emoji} ${s.mood.label}');
              },
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openPetStatus(context, ref, p),
          ),
      ],
    );
  }
}
