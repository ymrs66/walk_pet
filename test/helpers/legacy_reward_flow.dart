import 'dart:math' as math;

import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/services/rewarded_ad_limiter.dart';
import 'package:walk_pet/domain/services/rewarded_reward_flow.dart';

/// Phase 1a の形（回数の制限 [RewardedAdLimiter] と、食材を渡す処理）で
/// [RewardedRewardFlow] を作る（テスト用）。
///
/// Phase 1b で流れに「視聴ごとの ID」が加わった。旧データで動くとき（[LegacyGameStore]）と同じく、
/// 食材を渡してから回数を数え、同じ視聴の報酬は 1 回だけにする。
RewardedRewardFlow legacyRewardFlow({
  required RewardedAdLimiter limiter,
  required Future<RewardedAdOutcome> Function() showAd,
  required Future<void> Function(String foodId) grantFood,
  math.Random? random,
}) {
  final granted = <String>{};
  return RewardedRewardFlow(
    canWatch: () => limiter.canWatch,
    showAd: (_) => showAd(),
    grant: (sessionId, foodId) async {
      if (!granted.add(sessionId)) return AdGrantResult.duplicate;
      await grantFood(foodId);
      await limiter.recordRewardGranted();
      return AdGrantResult.granted;
    },
    random: random,
  );
}
