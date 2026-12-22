import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/island/island.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/pet_care.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../island/island_items.dart' show showResidentSheet;
import 'pets_screen.dart' show walkWithFlow;

/// なかま管理（Phase 4n）の操作：島へ送り出す・お迎えする・会いに行く。
/// プロフィール・島の住人・なかま・開発メニューで共用する

String homeAreaName(WidgetRef ref, PetGrowth pet) => IslandCatalog.area(
  IslandRules.homeArea(pet.speciesId, ref.read(islandProvider).unlocked),
).name;

/// 枠がいっぱいのときの説明（自動では送り出さない）
Future<void> showSlotsFull(BuildContext context, int raising) =>
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('slots-full'),
        scrollable: true,
        title: const Text('育成枠が いっぱいです'),
        content: Text(
          'いま $raising匹を 育てています（${PetCare.maxRaising}匹まで）。\n\n'
          'おとなになった子に「島で暮らしてもらう」と、枠が あきます。'
          'プロフィールから えらべます。\n\n'
          'お別れではありません。島で いつでも会えて、また お迎えもできます。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('わかった'),
          ),
        ],
      ),
    );

void _snack(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// 島で暮らしてもらう：確認 → 送り出す → 新しい暮らしのはじまり
Future<void> sendToIslandFlow(
  BuildContext context,
  WidgetRef ref,
  PetGrowth pet,
) async {
  final area = homeAreaName(ref, pet);
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      title: Text('${pet.name}に 島で暮らしてもらう？'),
      content: Text(
        '「$area」で、すきなように 暮らします。\n\n'
        '・名前や すがた、なかよし度、そだちは そのままです\n'
        '・いつでも 会いに行けます。おしゃべり・なでる・おくりものも できます\n'
        '・島の探索にも これまでどおり 出かけます\n'
        '・島にいるあいだは おさんぽ相棒になれず、歩いた分の そだちは ふえません\n'
        '・育成枠が あいていれば、また お迎えできます',
      ),
      actions: [
        TextButton(
          key: const Key('send-cancel'),
          onPressed: () => Navigator.pop(c, false),
          child: const Text('やめておく'),
        ),
        FilledButton(
          key: const Key('send-ok'),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('島で暮らしてもらう'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final block = await ref.read(gameActionsProvider).sendToIsland(pet.id);
  if (!context.mounted) return;
  if (block != null) return _snack(context, block.message);
  await _celebrate(
    context,
    pet,
    key: const Key('sent-to-island'),
    title: '🏝️ 新しい暮らしの はじまり',
    text: '${pet.name}は「$area」で 暮らしはじめました。\n「いつでも あそびに きてね！」',
  );
}

/// 育成中のなかまに お迎えする（パートナーは変わらない）
Future<void> welcomeBackFlow(
  BuildContext context,
  WidgetRef ref,
  PetGrowth pet,
) async {
  final raising = PetCare.raising(ref.read(petsProvider));
  if (!PetCare.hasRoom(raising)) return showSlotsFull(context, raising);
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      title: Text('${pet.name}を お迎えする？'),
      content: const Text(
        '育成中の なかまに もどります。\n'
        'そだち・なかよし度は そのままです。'
        'おさんぽ相棒は 変わりません（交代は「この子とおさんぽする」で できます）。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('やめておく'),
        ),
        FilledButton(
          key: const Key('welcome-ok'),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('お迎えする'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final block = await ref.read(gameActionsProvider).welcomeBack(pet.id);
  if (!context.mounted) return;
  if (block != null) return _snack(context, block.message);
  await _celebrate(
    context,
    pet,
    key: const Key('welcomed-back'),
    title: '🏠 おかえり！',
    text: '${pet.name}が 育成中の なかまに もどってきました。\n「また いっしょに くらせるね！」',
  );
}

Future<void> _celebrate(
  BuildContext context,
  PetGrowth pet, {
  required Key key,
  required String title,
  required String text,
}) => showDialog<void>(
  context: context,
  builder: (c) => AlertDialog(
    key: key,
    scrollable: true,
    title: Text(title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PetSprite(
          speciesId: pet.speciesId,
          stage: pet.stage,
          branch: pet.branch,
          form: pet.form,
          expression: PetExpression.delighted,
          size: 120,
          showBadge: false,
        ),
        const SizedBox(height: 8),
        Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(height: 1.6),
        ),
      ],
    ),
    actions: [
      FilledButton(
        key: const Key('care-close'),
        onPressed: () => Navigator.pop(c),
        child: const Text('にっこり'),
      ),
    ],
  ),
);

/// その子の暮らしかたと、できる操作（プロフィール・島の住人の画面）
class PetCareActions extends ConsumerWidget {
  const PetCareActions({super.key, required this.pet, this.visit = false});
  final PetGrowth pet;

  /// 「会いに行く」も出す（プロフィール）
  final bool visit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final block = PetCare.sendBlock(
      pet,
      PetCare.raising(ref.watch(petsProvider)),
    );
    return Column(
      key: const Key('pet-care'),
      children: [
        Text(
          pet.isFree
              ? '🏝️ 島で 自由に 暮らしています'
              : pet.isPartner
              ? '👣 いっしょにおさんぽ中'
              : '🏠 育成中の なかま',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          children: [
            if (visit && !pet.isPartner)
              OutlinedButton(
                key: const Key('care-visit'),
                onPressed: () => showResidentSheet(context, ref, pet),
                child: const Text('会いに行く'),
              ),
            // おさんぽ相棒にする（Ver.2.1。ホームのステータスからも、必ず押せる）
            if (!pet.isFree && !pet.isPartner)
              FilledButton.tonal(
                key: const Key('care-walk-with'),
                onPressed: () => walkWithFlow(context, ref, pet),
                child: const Text('この子とおさんぽする'),
              ),
            if (pet.isFree)
              FilledButton.tonal(
                key: const Key('care-welcome'),
                onPressed: () => welcomeBackFlow(context, ref, pet),
                child: const Text('お迎えする'),
              )
            else if (block == null)
              OutlinedButton(
                key: const Key('care-send'),
                onPressed: () => sendToIslandFlow(context, ref, pet),
                child: const Text('島で暮らしてもらう'),
              ),
          ],
        ),
        if (visit && (block == PetCareBlock.partner) ||
            block == PetCareBlock.notGrown)
          Text(
            block!.message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
          ),
      ],
    );
  }
}
