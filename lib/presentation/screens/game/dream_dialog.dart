import 'package:flutter/material.dart';

import '../../../domain/collection/collection.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/species.dart';
import '../../widgets/pet2/pet_sprite.dart';

/// 変身した直後の案内（Ver.2.1。ホーム・もちもの共通）：姿と「ゆめのちから」
Future<void> showDreamDialog(BuildContext context, PetGrowth pet) {
  final form = DreamForm.all.where((f) => f.id == pet.form).firstOrNull;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const Key('dream-dialog'),
      scrollable: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Row(
        children: [
          Text('✨', style: TextStyle(fontSize: 28)),
          SizedBox(width: 8),
          Text('変身しました！'),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PetSprite(
            speciesId: pet.speciesId,
            stage: pet.stage,
            branch: pet.branch,
            form: pet.form,
            size: 96,
          ),
          const SizedBox(height: 16),
          Text(
            '${pet.name}が ${form?.name ?? 'ゆめのすがた'} の姿になりました！',
            style: const TextStyle(fontSize: 16),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            '3日間、この姿です。',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
            textAlign: TextAlign.center,
          ),
          DreamPowerNote(pet: pet),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('すごい！', style: TextStyle(fontSize: 16)),
        ),
      ],
    ),
  );
}

/// 「ゆめのちから」の短い説明（変身の案内の中に出す）
class DreamPowerNote extends StatelessWidget {
  const DreamPowerNote({super.key, required this.pet});
  final PetGrowth pet;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('dream-power-note'),
    margin: const EdgeInsets.only(top: 14),
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    decoration: BoxDecoration(
      color: const Color(0xFFEFEBFA),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      '🌙 ゆめのちから　${DreamPower.charge}回\n'
      '${pet.name}と いっしょに歩くと、島の探索で なにも見つからなかったときに、'
      'たからものを 見つけてくれるかも！'
      '${pet.isPartner ? '' : '\n（おさんぽ相棒にすると はたらくよ）'}',
      style: const TextStyle(fontSize: 13, height: 1.6),
    ),
  );
}
