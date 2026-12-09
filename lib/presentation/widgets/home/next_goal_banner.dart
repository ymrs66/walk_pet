// ホーム画面の部品（Phase 1a 手順7で home_screen.dart から分割。表示・動作は変更なし）
import 'package:flutter/material.dart';
import '../../../domain/services/reward_service.dart';
import '../food_helpers.dart';

// =============================================================
// Next Goal Banner — 次目標 & 受取可能ハイライト
// =============================================================

class NextGoalBanner extends StatelessWidget {
  final List<RewardStatus> rewardStatuses;
  final int currentSteps;
  final bool stepLoadFailed;

  const NextGoalBanner({
    super.key,
    required this.rewardStatuses,
    required this.currentSteps,
    this.stepLoadFailed = false,
  });

  @override
  Widget build(BuildContext context) {
    // 歩数取得失敗時は案内表示
    if (stepLoadFailed) {
      return _buildBanner(
        color: Colors.grey.shade50,
        borderColor: Colors.grey.shade200,
        emoji: '📊',
        title: '歩数取得後に表示されます',
        titleColor: Colors.grey.shade600,
        subtitle: '歩数データを確認してください',
        subtitleColor: Colors.grey.shade400,
      );
    }
    if (rewardStatuses.isEmpty) return const SizedBox.shrink();

    // 受取可能な報酬を探す
    final available = rewardStatuses.where(
      (rs) => rs.status == RewardStatusType.available,
    );
    if (available.isNotEmpty) {
      return _buildBanner(
        gradient: LinearGradient(
          colors: [Colors.amber.shade200, Colors.orange.shade200],
        ),
        emoji: '🎁',
        title: '受け取れる報酬が ${available.length}個 あります！',
        titleColor: Colors.brown.shade800,
        subtitle: '報酬を受け取って、もちものから食べさせよう！',
        subtitleColor: Colors.brown.shade500,
        trailing: const Icon(Icons.arrow_downward, size: 18),
      );
    }

    // 次のロック中報酬を探す
    final nextLocked = rewardStatuses
        .where((rs) => rs.status == RewardStatusType.locked)
        .toList();
    if (nextLocked.isNotEmpty) {
      final next = nextLocked.first;
      final remaining = next.food.requiredSteps - currentSteps;
      return _buildBanner(
        color: Colors.blue.shade50,
        borderColor: Colors.blue.shade100,
        emoji: foodEmoji(next.food.id),
        title: 'あと $remaining歩で ${next.food.name}！',
        titleColor: Colors.blue.shade800,
        subtitle: '歩いて食材をみつけよう 🚶',
        subtitleColor: Colors.blue.shade400,
      );
    }

    // 全て受取済み
    return _buildBanner(
      color: Colors.green.shade50,
      emoji: '✅',
      title: 'きょうの報酬はすべて受取済み！',
      titleColor: Colors.green.shade700,
      subtitle: '今日はひと休み。明日も歩こう！',
      subtitleColor: Colors.green.shade400,
    );
  }

  Widget _buildBanner({
    Gradient? gradient,
    Color? color,
    Color? borderColor,
    required String emoji,
    required String title,
    required Color titleColor,
    required String subtitle,
    required Color subtitleColor,
    Widget? trailing,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        gradient: gradient,
        color: gradient == null ? color : null,
        borderRadius: BorderRadius.circular(12),
        border: borderColor != null ? Border.all(color: borderColor) : null,
      ),
      child: Row(
        children: [
          Text(emoji, style: const TextStyle(fontSize: 24)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12, color: subtitleColor),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
