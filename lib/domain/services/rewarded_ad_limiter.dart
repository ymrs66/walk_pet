import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import 'ad_policy.dart';

import '../../core/clock.dart';
import 'step_sync_coordinator.dart';

/// リワード広告（動画）の1日の回数制限（Phase 1a 手順12）
///
/// - 1日 [dailyLimit] 回まで
/// - 数えるのは「最後まで見て食材を受け取れた」回だけ（失敗・途中で閉じたは数えない）
/// - 日付が変わると0回に戻る
///
/// 新しい保存キーを2つ使う（既存のキー・保存形式は変えない）。
/// ゲームデータではないため「データをリセット」では消さない（リセットで回数が戻らないように）。
class RewardedAdLimiter {
  static const dailyLimit = AdPolicyConfig.rewardedDailyLimit;
  static const dateKey = 'rewarded_ad_date';
  static const countKey = 'rewarded_ad_count';

  final SharedPreferences _prefs;
  RewardedAdLimiter(this._prefs);

  static String _today() => StepSyncCoordinator.dateString(AppClock.now());

  /// 今日、受け取った回数（日付が違う・壊れた値は0回）
  int watchedToday() {
    if (_prefs.get(dateKey) != _today()) return 0;
    final c = _prefs.get(countKey);
    return c is int && c > 0 ? c : 0;
  }

  /// 今日あと何回見られるか
  int get remainingToday => math.max(0, dailyLimit - watchedToday());

  bool get canWatch => remainingToday > 0;

  /// 食材を渡した後に呼ぶ。
  ///
  /// 回数 → 日付の順に書く。間でアプリが落ちても「前の日付＋新しい回数」になり、
  /// 0回として読まれる（利用者に不利な側＝見られなくなる側には倒れない）。
  Future<void> recordRewardGranted() async {
    final next = watchedToday() + 1;
    await _prefs.setInt(countKey, next);
    await _prefs.setString(dateKey, _today());
  }
}
