import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/pet_care.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import 'pet_care.dart';

/// 開発メニュー：なかま管理（Phase 4n）。開発用データのときだけ変えられる
class PetCareDevSection extends ConsumerWidget {
  const PetCareDevSection({super.key, required this.canEdit});
  final bool canEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pets = ref.watch(petsProvider);
    final raising = PetCare.raising(pets);
    Future<void> fillTo(int n) async {
      for (var i = raising; i < n; i++) {
        await ref
            .read(gameActionsProvider)
            .devAddResident(
              SpeciesCatalog.all[i % SpeciesCatalog.all.length].id,
            );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '育成枠 $raising / ${PetCare.maxRaising}　自由に暮らす仲間 ${PetCare.free(pets)}匹',
          key: const Key('dev-care-status'),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            OutlinedButton(
              key: const Key('dev-care-fill'),
              onPressed: canEdit && PetCare.hasRoom(raising)
                  ? () => fillTo(PetCare.maxRaising)
                  : null,
              child: const Text('枠をいっぱいにする'),
            ),
            OutlinedButton(
              key: const Key('dev-care-over'),
              onPressed: canEdit ? () => fillTo(raising + 1) : null,
              child: const Text('枠より多くする（更新前の人の状態）'),
            ),
          ],
        ),
        for (final p in pets)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${p.name}（なかよし ${p.affinity}・そだち ${p.energy}）'),
            subtitle: Text(
              '${p.isPartner
                  ? 'パートナー'
                  : p.isFree
                  ? '自由住人'
                  : '育成中の住人'}　${p.id}',
            ),
            trailing: p.isPartner
                ? null
                : TextButton(
                    onPressed: !canEdit
                        ? null
                        : p.isFree
                        ? () => welcomeBackFlow(context, ref, p)
                        : () => sendToIslandFlow(context, ref, p),
                    child: Text(p.isFree ? 'お迎え' : '送り出す'),
                  ),
          ),
      ],
    );
  }
}
