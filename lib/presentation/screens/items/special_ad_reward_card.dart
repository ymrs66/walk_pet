import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/items/special_items.dart';
import '../../../domain/services/rewarded_reward_flow.dart';
import '../../providers/ad_providers.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/home/home_dialogs.dart';
import '../inventory_screen.dart' show rewardFlowMessage;

/// 動画を見て、選んだ特殊アイテムをもらう（Phase 4k）。
///
/// - 見る前に、もらえる物・効果・残り回数を出し、「動画を見る」を押したときだけ広告を出す
/// - 食材の動画と合わせて 1 日 3 回まで（回数の数え方・二重に渡さないしくみは食材と同じ）
/// - 歩数・健康データは、出す条件にも・物選びにも・広告 SDK にも使わない
/// - いまは開発用データ＋テスト広告だけ（[specialAdRewardsEnabledProvider]）
class SpecialAdRewardCard extends ConsumerStatefulWidget {
  const SpecialAdRewardCard({super.key});

  @override
  ConsumerState<SpecialAdRewardCard> createState() =>
      _SpecialAdRewardCardState();
}

class _SpecialAdRewardCardState extends ConsumerState<SpecialAdRewardCard> {
  Future<void> _watch(SpecialItem item) async {
    final remaining = ref.read(adRewardsRemainingProvider);
    if (remaining <= 0) {
      _message(const RewardFlowResult(RewardFlowStatus.limitReached));
      return;
    }
    final go = await confirmRewardedAd(
      context,
      remaining: remaining,
      description: '',
      item: item,
    );
    if (!go || !mounted) return;
    final controller = ref.read(adRewardControllerProvider);
    controller.onLateResult = _message;
    _message(await controller.watch('special_items', specialItemId: item.id));
  }

  void _message(RewardFlowResult result) {
    if (!mounted) return;
    final item = result.specialItemId == null
        ? null
        : SpecialItems.byId(result.specialItemId!);
    if (result.status == RewardFlowStatus.granted && item != null) {
      cheerPet(ref.read(petJoyProvider.notifier), '${item.name}をもらった！ やったー！');
    }
    final text = result.status == RewardFlowStatus.cancelled
        ? '最後まで見ると どうぐがもらえます（回数は減っていません）'
        : rewardFlowMessage(result);
    if (text == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final remaining = ref.watch(adRewardsRemainingProvider);
    return Card(
      key: const Key('special-ad-card'),
      elevation: 0,
      color: const Color(0xFFFFF1E0),
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '🎬 動画を見て どうぐをもらう（内部テスト）',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              'えらんだ どうぐを 1つもらえます。食材の動画と合わせて '
              'きょう あと $remaining回',
              key: const Key('special-ad-remaining'),
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
            const SizedBox(height: 4),
            for (final id in RewardedRewardFlow.specialItems)
              if (SpecialItems.byId(id) case final item?)
                ListTile(
                  key: Key('special-ad-$id'),
                  contentPadding: EdgeInsets.zero,
                  leading: Text(
                    item.emoji,
                    style: const TextStyle(fontSize: 26),
                  ),
                  title: Text(item.name),
                  subtitle: Text(
                    item.description,
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: const Icon(Icons.play_circle_outline),
                  onTap: () => _watch(item),
                ),
          ],
        ),
      ),
    );
  }
}
