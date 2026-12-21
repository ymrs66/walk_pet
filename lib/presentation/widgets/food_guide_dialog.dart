import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/food.dart';
import '../../domain/items/food_guide.dart';
import '../../domain/island/material_guide.dart';
import '../../domain/services/reward_service.dart';
import '../providers/growth_providers.dart';
import '../providers/providers.dart';
import '../providers/tab_request.dart';
import 'food_helpers.dart';

/// 食材の「手に入れ方」（Ver.2.1。報告書 171 §2）。ごはんを選ぶ画面から開く。
/// 文はすべて [FoodGuide] から（もちもの・図鑑から開くときも同じ部品を使う）
Future<void> showFoodGuide(BuildContext context, Food food) => showDialog<void>(
  context: context,
  builder: (_) => _FoodGuideDialog(food: food),
);

class _FoodGuideDialog extends ConsumerWidget {
  const _FoodGuideDialog({required this.food});
  final Food food;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(discoveriesProvider);
    final island = ref.watch(islandProvider);
    final hasIsland = ref.watch(growthSupportedProvider);
    final step = ref.watch(stepProvider).valueOrNull;
    final claimed = ref
        .watch(rewardStatusListProvider)
        .any(
          (s) => s.food.id == food.id && s.status == RewardStatusType.claimed,
        );
    final today = FoodGuide.today(
      food,
      claimed: claimed,
      steps: step == null || step.loadFailed ? null : step.steps,
    );
    final others = FoodGuide.others(food);
    final loved = FoodGuide.lovedBy(food, found);
    final notSame = FoodGuide.notSame(food, found);
    final islandFoods = hasIsland
        ? FoodGuide.islandLookAlikes(food, found)
        : const [];
    final rows = <(String, String)>[
      ('分類', food.kind == FoodKind.normal ? 'ふつうの食材' : '変身の木の実（ふしぎな食材）'),
      ('手に入れ方', [FoodGuide.steps(food), ?today].join('\n')),
      if (others.isNotEmpty) ('ほかにも', others.join('\n')),
      if (loved.isNotEmpty) ('だいすきな子', '${loved.join('・')} ♥'),
      if (notSame != null) ('ちがう物', notSame),
      for (final m in islandFoods)
        (
          '島の「${m.name}」（島のたべもの）',
          '${FoodGuide.islandSource(m, island.unlocked)}\n'
              'あげるときは ${MaterialGuide.place(m)}',
        ),
    ];
    return AlertDialog(
      key: const Key('food-guide'),
      scrollable: true,
      title: Column(
        children: [
          Text(foodEmoji(food.id), style: const TextStyle(fontSize: 44)),
          Text(
            '${food.name}の 手に入れ方',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
                  Text(
                    value,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      actions: [
        if (islandFoods.isNotEmpty)
          FilledButton(
            key: const Key('food-guide-island'),
            onPressed: () {
              // ごはんの画面も閉じて、島のタブへ（エリアは選ばない：探索先は毎回かわるため）
              Navigator.of(context).popUntil((r) => r.isFirst);
              openShellTab(ref, ShellTab.island);
            },
            child: const Text('しまへ'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('とじる'),
        ),
      ],
    );
  }
}
