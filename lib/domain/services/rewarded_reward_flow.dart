import 'dart:async';
import 'dart:math' as math;

import '../../data/store/game_store.dart';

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

  /// 同じ広告の報酬はもう渡している（通知が 2 回届いた）
  alreadyGranted,
}

class RewardFlowResult {
  final RewardFlowStatus status;

  /// 受け取った食材のID（granted のときだけ）
  final String? foodId;

  /// 受け取った特殊アイテムのID（Phase 4k。選んで見たときだけ）
  final String? specialItemId;

  const RewardFlowResult(this.status, [this.foodId, this.specialItemId]);
}

/// 動画で食材をもらう流れ（Phase 1a 手順12、Phase 1b で視聴ごとの ID を追加）
///
/// 広告SDKに依存する部分（[showAd]）と、食材を渡す部分（[grant]）を外から渡すため、
/// Windows の自動テストで成功・失敗・キャンセル・上限・日付変更を確かめられる。
///
/// - 広告を表示するたびに **視聴ごとの ID** を作る。報酬はその ID で 1 回だけ渡す
///   （SDK の通知が 2 回届いても、保存先が二重に渡さない）。
/// - 1 日の上限は、広告を表示する前に確かめる（見始めた広告は、最後まで見れば必ず渡す）。
class RewardedRewardFlow {
  /// もらえる食材（変わらず、ふつうの食材3種からランダム）
  static const rewardFoods = ['kinomi', 'ninjin', 'osakana'];

  /// 動画で選べる特殊アイテム（Phase 4k）。どれも「ゲームの中だけで使える・譲れない」もの。
  /// 選んだ物を必ず渡す（ランダムではない）
  static const specialItems = [
    'boost_shoes',
    'friendship_berry',
    'souvenir_bag',
  ];

  /// 今日まだ見られるか
  final bool Function() canWatch;

  /// 広告を表示する（[sessionId] はこの視聴の ID）
  final Future<RewardedAdOutcome> Function(String sessionId) showAd;

  /// 食材を渡し、回数を数える（同じ [sessionId] では 1 回だけ）
  final Future<AdGrantResult> Function(String sessionId, String foodId) grant;

  final math.Random _random;
  final String Function() _newSessionId;

  /// 視聴ごとの、見る前に選んだ特殊アイテム（後から届いた報酬でも、その視聴で選んだ物を渡す）
  final Map<String, String> _chosen = {};

  bool _running = false;
  String? _lastSessionId;

  RewardedRewardFlow({
    required this.canWatch,
    required this.showAd,
    required this.grant,
    math.Random? random,
    String Function()? newSessionId,
  }) : _random = random ?? math.Random(),
       _newSessionId = newSessionId ?? _randomId;

  static String _randomId() {
    final r = math.Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  /// [specialItemId]：見る前に選んだ特殊アイテム（null ならこれまでどおり食材からランダム）
  Future<RewardFlowResult> run({String? specialItemId}) async {
    assert(specialItemId == null || specialItems.contains(specialItemId));
    if (_running) return const RewardFlowResult(RewardFlowStatus.busy);
    if (!canWatch()) {
      return const RewardFlowResult(RewardFlowStatus.limitReached);
    }
    _running = true;
    try {
      final sessionId = _newSessionId();
      _lastSessionId = sessionId;
      if (specialItemId != null) _chosen[sessionId] = specialItemId;
      final outcome = await showAd(sessionId);
      switch (outcome) {
        case RewardedAdOutcome.notReady:
          return const RewardFlowResult(RewardFlowStatus.notReady);
        case RewardedAdOutcome.failedToShow:
          return const RewardFlowResult(RewardFlowStatus.failed);
        case RewardedAdOutcome.closedWithoutReward:
          return const RewardFlowResult(RewardFlowStatus.cancelled);
        case RewardedAdOutcome.earned:
          return await _grant(sessionId);
      }
    } finally {
      _running = false;
    }
  }

  /// 最後に表示した広告の視聴の ID（テストで確かめるため。報酬を渡すときには使わない）
  String? get lastSessionId => _lastSessionId;

  /// 「途中で閉じた」と判断した後に、報酬の通知が届いたとき（その広告1回につき1回だけ呼ばれる）。
  /// 最後まで見ているので、上限にかかわらず渡す（見始めた時点では上限前だったため）。
  /// [sessionId] は**その通知を出した広告の視聴の ID**（SDK の通知と一緒に渡す）。
  /// 「最後の視聴」を推測して使わない（別の広告の報酬と混同しないため。Phase 1b-Ads）。
  Future<RewardFlowResult> grantLateReward(String sessionId) =>
      _grant(sessionId);

  Future<RewardFlowResult> _grant(String sessionId) async {
    final special = _chosen[sessionId];
    if (special != null) {
      return switch (await grant(sessionId, special)) {
        AdGrantResult.granted => RewardFlowResult(
          RewardFlowStatus.granted,
          null,
          special,
        ),
        AdGrantResult.duplicate => const RewardFlowResult(
          RewardFlowStatus.alreadyGranted,
        ),
      };
    }
    final foodId = rewardFoods[_random.nextInt(rewardFoods.length)];
    switch (await grant(sessionId, foodId)) {
      case AdGrantResult.granted:
        return RewardFlowResult(RewardFlowStatus.granted, foodId);
      case AdGrantResult.duplicate:
        return const RewardFlowResult(RewardFlowStatus.alreadyGranted);
    }
  }
}
