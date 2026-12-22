import 'package:flutter/material.dart';

import '../../../domain/collection/collection.dart';
import '../../../domain/help/help_topics.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/species.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../help/help_widgets.dart';

/// 変身したときの言葉。単語の途中で折り返さないように、切れ目で改行する（ホーム・もちもの共通。Ver.2.1）
class DreamWords {
  static const title = 'ゆめのすがたに\nなったよ！';
  static const days = '3日のあいだ、このすがたで\nいっしょに すごせるよ';
  static String became(String name, String? form) =>
      form == null ? '$nameが\nゆめのすがたに なったよ！' : '$nameが\n「$form」に なったよ！';
}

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
          Expanded(child: Text(DreamWords.title)),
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
            DreamWords.became(pet.name, form?.name),
            style: const TextStyle(fontSize: 16),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            DreamWords.days,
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
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '🌙 ゆめのちから　${DreamPower.charge}回\n'
          '${pet.name}と いっしょに歩くと、島の探索で なにも見つからなかったときに、'
          'たからものを 見つけてくれるかも！'
          '${pet.isPartner ? '' : '\n（おさんぽ相棒にすると はたらくよ）'}',
          style: const TextStyle(fontSize: 13, height: 1.6),
        ),
        const DreamHelpButton(),
      ],
    ),
  );
}

/// 「ゆめのちから」のくわしい説明（ヘルプと同じ文）を開く。変身の案内・図鑑の「思い出」・ステータスで使う
class DreamHelpButton extends StatelessWidget {
  const DreamHelpButton({super.key});

  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: const Key('dream-help'),
    style: TextButton.styleFrom(padding: EdgeInsets.zero),
    onPressed: () => showHelpTopic(context, HelpTopics.dream),
    icon: const Icon(Icons.info_outline, size: 18),
    label: const Text('ゆめのちからって？', style: TextStyle(fontSize: 13)),
  );
}
