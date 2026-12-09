import 'dart:async';
import 'dart:math' as math;

import 'rewarded_ad_limiter.dart';

/// 動画広告を表示した結果（AdService から返る）
enum RewardedAdOutcome {
  /// 最後まで見て、報酬の条件を満たした（onUserEarnedReward が呼ばれた）
  earned,

  /// 途中で閉じた（報酬の条件を満たしていない）
  closedWithoutReward,

  /// 表示に失敗した
  failedToShow,

  /// まだ読み込めていない
  notReady,
}

/// 広告1回分の通知を受けて、結果を1つに決める（Phase 1a 総合レビューで追加）
///
/// SDK は「報酬の通知（onUserEarnedReward）」と「閉じた通知」の順番を決めていない。
/// - 報酬の通知が来たら、閉じるのを待たずにすぐ [RewardedAdOutcome.earned]
///   （広告を開いたまま強制終了されても、その前に受け取りを始められる）
/// - 報酬の通知なしで閉じたら、[lateRewardWait] だけ待って「途中で閉じた」
/// - その後に報酬の通知が届いたら、[onLateReward] を1回だけ呼ぶ（報酬を失わない）
/// - 同じ広告で報酬の通知が2回来ても、2回目は無視する（二重に渡さない）
class RewardedAdSession {
  static const lateRewardWait = Duration(milliseconds: 800);

  final void Function()? onLateReward;
  final Completer<RewardedAdOutcome> _completer = Completer();
  bool _earned = false;

  RewardedAdSession({this.onLateReward});

  Future<RewardedAdOutcome> get result => _completer.future;

  void onEarned() {
    if (_earned) return;
    _earned = true;
    if (!_completer.isCompleted) {
      _completer.complete(RewardedAdOutcome.earned);
    } else {
      onLateReward?.call();
    }
  }

  void onDismissed() {
    if (_earned) return;
    Timer(lateRewardWait, () {
      if (!_completer.isCompleted) {
        _completer.complete(RewardedAdOutcome.closedWithoutReward);
      }
    });
  }

  void onFailedToShow() {
    if (!_completer.isCompleted) {
      _completer.complete(RewardedAdOutcome.failedToShow);
    }
  }
}

/// 「動画を見て食材をもらう」1回分の結果
enum RewardFlowStatus {
  granted,
  limitReached,
  notReady,
  cancelled,
  failed,

  /// すでに表示中（二重タップ）
  busy,
}

class RewardFlowResult {
  final RewardFlowStatus status;

  /// 受け取った食材のID（granted のときだけ）
  final String? foodId;

  const RewardFlowResult(this.status, [this.foodId]);
}

/// 動画で食材をもらう流れ（Phase 1a 手順12）
///
/// 広告SDKに依存する部分（[showAd]）と、食材を渡す部分（[grantFood]）を外から渡すため、
/// Windows の自動テストで成功・失敗・キャンセル・上限・日付変更を確かめられる。
class RewardedRewardFlow {
  /// もらえる食材（変わらず、ふつうの食材3種からランダム）
  static const rewardFoods = ['kinomi', 'ninjin', 'osakana'];

  final RewardedAdLimiter limiter;
  final Future<RewardedAdOutcome> Function() showAd;
  final Future<void> Function(String foodId) grantFood;
  final math.Random _random;

  bool _running = false;

  RewardedRewardFlow({
    required this.limiter,
    required this.showAd,
    required this.grantFood,
    math.Random? random,
  }) : _random = random ?? math.Random();

  Future<RewardFlowResult> run() async {
    if (_running) return const RewardFlowResult(RewardFlowStatus.busy);
    if (!limiter.canWatch) {
      return const RewardFlowResult(RewardFlowStatus.limitReached);
    }
    _running = true;
    try {
      final outcome = await showAd();
      switch (outcome) {
        case RewardedAdOutcome.notReady:
          return const RewardFlowResult(RewardFlowStatus.notReady);
        case RewardedAdOutcome.failedToShow:
          return const RewardFlowResult(RewardFlowStatus.failed);
        case RewardedAdOutcome.closedWithoutReward:
          return const RewardFlowResult(RewardFlowStatus.cancelled);
        case RewardedAdOutcome.earned:
          return await _grant();
      }
    } finally {
      _running = false;
    }
  }

  /// 「途中で閉じた」と判断した後に、報酬の通知が届いたとき（その広告1回につき1回だけ呼ばれる）。
  /// 最後まで見ているので、上限にかかわらず渡す（見始めた時点では上限前だったため）。
  Future<RewardFlowResult> grantLateReward() => _grant();

  Future<RewardFlowResult> _grant() async {
    final foodId = rewardFoods[_random.nextInt(rewardFoods.length)];
    // 食材を渡してから回数を数える（渡せなかったときは回数を減らさない）
    await grantFood(foodId);
    await limiter.recordRewardGranted();
    return RewardFlowResult(RewardFlowStatus.granted, foodId);
  }
}
