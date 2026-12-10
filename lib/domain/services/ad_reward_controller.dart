import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/store/game_store.dart';
import 'ad_policy.dart';
import 'rewarded_reward_flow.dart';

/// リワード広告を読み込み・表示する部分（広告 SDK。`AdService` が実装する。テストでは差し替える）
abstract class RewardedShower {
  void loadRewarded();

  /// 読み込み済みの広告を捨てる（同意を変えたとき）
  void discardRewarded();

  Future<RewardedAdOutcome> showRewarded({
    VoidCallback? onLateReward,
    VoidCallback? onShowed,
    VoidCallback? onDismissed,
    VoidCallback? onFailed,
  });
}

/// 「動画を見て食材をもらう」（ホームともちものの画面で共有。Phase 1b-Ads）。
///
/// - 1 日の上限はホームともちもので共有（保存先の `ad_events` で数える）。
/// - 視聴ごとの ID と、SDK の通知（表示・閉じた・失敗・報酬）を必ず結び付ける。
///   後から届いた報酬もその視聴の ID で渡す（最後の視聴を推測しない）。
/// - 全画面広告は同時に 1 つだけ（[FullScreenAdGate]）。表示・閉じた時刻は履歴に残し、
///   リワードを閉じてから 5 分はインタースティシャルを出さない。
class AdRewardController {
  AdRewardController({
    required this.store,
    required this.gate,
    required this.shower,
    required int Function() remaining,
  }) : _remaining = remaining;

  final GameStore store;
  final FullScreenAdGate gate;
  final RewardedShower shower;
  final int Function() _remaining;

  /// 後から届いた報酬を渡した結果（表示中の画面がメッセージを出す）
  void Function(RewardFlowResult result)? onLateResult;

  /// 視聴ごとの表示場所（後から届いた報酬の記録にも使う）
  final Map<String, String> _placements = {};
  String _nextPlacement = 'inventory';

  late final RewardedRewardFlow flow = RewardedRewardFlow(
    canWatch: () => _remaining() > 0,
    showAd: _show,
    grant: (sessionId, foodId) => store.grantAdReward(
      sessionId: sessionId,
      foodId: foodId,
      placement: _placements[sessionId] ?? _nextPlacement,
    ),
  );

  /// 動画を見る（[placement] は `home`・`inventory`）
  Future<RewardFlowResult> watch(String placement) async {
    _nextPlacement = placement;
    final result = await flow.run();
    if (result.status == RewardFlowStatus.notReady) shower.loadRewarded();
    return result;
  }

  Future<RewardedAdOutcome> _show(String sessionId) async {
    if (!gate.tryAcquire()) return RewardedAdOutcome.notReady;
    final placement = _nextPlacement;
    _placements[sessionId] = placement;
    var released = false;
    void release() {
      if (released) return;
      released = true;
      gate.release();
    }

    void record(String event) => unawaited(
      store.recordAdEvent(
        sessionId: sessionId,
        format: 'rewarded',
        placement: placement,
        event: event,
      ),
    );

    final outcome = await shower.showRewarded(
      onShowed: () => record('shown'),
      onDismissed: () {
        record('dismissed');
        release();
      },
      onFailed: () {
        record('failed');
        release();
      },
      onLateReward: () => _late(sessionId),
    );
    if (outcome == RewardedAdOutcome.notReady) release();
    return outcome;
  }

  Future<void> _late(String sessionId) async {
    final result = await flow.grantLateReward(sessionId);
    onLateResult?.call(result);
  }
}
