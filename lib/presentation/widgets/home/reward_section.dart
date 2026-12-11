// ホーム画面の部品（Phase 1a 手順7で home_screen.dart から分割。表示・動作は変更なし）
import 'package:flutter/material.dart';
import '../../../data/models/food.dart';
import '../../../domain/services/reward_service.dart';
import '../food_helpers.dart';

// =============================================================
// Reward Section
// =============================================================

class RewardSection extends StatelessWidget {
  final List<RewardStatus> rewardStatuses;
  final int currentSteps;
  final bool stepLoadFailed;
  final Future<void> Function(String foodId) onClaim;

  const RewardSection({
    super.key,
    required this.rewardStatuses,
    required this.currentSteps,
    this.stepLoadFailed = false,
    required this.onClaim,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '🎁 きょうの報酬',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            // 歩数取得失敗時は報酬判定せず案内
            if (stepLoadFailed)
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Text(
                  '歩数取得後に判定します',
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                ),
              )
            else ...[
              ...rewardStatuses.map(
                (rs) => RewardTile(
                  rewardStatus: rs,
                  currentSteps: currentSteps,
                  onClaim: () => onClaim(rs.food.id),
                ),
              ),
              if (rewardStatuses.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(8.0),
                  child: Text('歩数を読み込み中...'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class RewardTile extends StatelessWidget {
  final RewardStatus rewardStatus;
  final int currentSteps;
  final VoidCallback onClaim;

  const RewardTile({
    super.key,
    required this.rewardStatus,
    required this.currentSteps,
    required this.onClaim,
  });

  @override
  Widget build(BuildContext context) {
    final food = rewardStatus.food;
    final status = rewardStatus.status;
    final emoji = foodEmoji(food.id);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(emoji, style: const TextStyle(fontSize: 32)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  food.name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 1),
                // 食材の世界観サブ文言
                Text(
                  food.description,
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.brown.shade300,
                    fontStyle: FontStyle.italic,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _subtitleText(food, status),
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
              ],
            ),
          ),
          _buildTrailing(status),
        ],
      ),
    );
  }

  String _subtitleText(Food food, RewardStatusType status) {
    final effectLabel = food.kind == FoodKind.normal
        ? 'なかよし +${food.expValue}'
        : '変身アイテム';
    switch (status) {
      case RewardStatusType.claimed:
        return '${food.requiredSteps}歩  ・  $effectLabel';
      case RewardStatusType.available:
        return '${food.requiredSteps}歩 達成！  ・  $effectLabel';
      case RewardStatusType.locked:
        final remaining = food.requiredSteps - currentSteps;
        return 'あと $remaining歩  ・  $effectLabel';
    }
  }

  Widget _buildTrailing(RewardStatusType status) {
    switch (status) {
      case RewardStatusType.claimed:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.grey.shade200,
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Text(
            '✓ 受取済み',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
        );
      case RewardStatusType.available:
        return ElevatedButton(
          onPressed: onClaim,
          style: ElevatedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          ),
          child: const Text('受け取る', style: TextStyle(fontSize: 13)),
        );
      case RewardStatusType.locked:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '🔒 未到達',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade500),
          ),
        );
    }
  }
}
