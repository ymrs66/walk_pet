import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/clock.dart';

/// 広告の表示の条件・頻度の設定（報告書59 §2、Phase 1b-Ads）。
///
/// **数値はここだけで変える**。公開後の利用状況を見て調整する初期値（控えめ）。
class AdPolicyConfig {
  const AdPolicyConfig({
    this.minOpenCount = 3,
    this.minSessionTime = const Duration(seconds: 60),
    this.minActions = 3,
    this.minInterval = const Duration(minutes: 5),
    this.interstitialDailyMax = 3,
    this.sessionResetAfter = const Duration(minutes: 30),
    this.minSinceResume = const Duration(seconds: 10),
    this.adExpiry = const Duration(hours: 1),
    this.maxShowDelay = const Duration(seconds: 1),
    this.retryBackoff = const [
      Duration(minutes: 1),
      Duration(minutes: 2),
      Duration(minutes: 4),
    ],
  });

  /// アプリを開いた回数がこの回数以上（インストールした日は別に除く）
  final int minOpenCount;

  /// 今回の利用（前面にいる時間）がこの時間以上
  final Duration minSessionTime;

  /// その日の対象の操作（ごはん・変身）がこの回数以上。表示したら 0 に戻す
  final int minActions;

  /// 前回の全画面広告（形式を問わない。リワードも含む）が終わってからの間隔
  final Duration minInterval;

  /// インタースティシャルの 1 日の上限
  final int interstitialDailyMax;

  /// リワード（動画で食材をもらう）の 1 日の上限。ホームともちものの画面で共有
  /// （`RewardedAdLimiter.dailyLimit` もこの値を使う）
  static const rewardedDailyLimit = 3;

  /// この時間以上離れてから戻ったら「今回の利用」を数え直し、開いた回数に数える
  final Duration sessionResetAfter;

  /// アプリに戻った直後はこの時間、全画面広告を出さない
  final Duration minSinceResume;

  /// 読み込んだ全画面広告を捨てて読み直すまでの時間
  final Duration adExpiry;

  /// 画面の切り替えから表示まで、これより遅れたら出さない（遅れて突然出ないように）
  final Duration maxShowDelay;

  /// 読み込みに失敗したときの再読み込みの間隔（1 回の利用でこの回数まで）
  final List<Duration> retryBackoff;

  static const standard = AdPolicyConfig();
}

/// インタースティシャルの表示場所の**候補**（報告書 104 §4。まだ採用していない）。
///
/// もちもの・図鑑・しま・きろくを [minStay] 以上見てから、ホームに戻ったとき。
/// 開発用データ ＋ テスト広告 ＋ 開発メニューのスイッチがそろったときだけ試せる。
/// 出してよいかの最後の判断（1 日 3 回・5 分の間隔など）は、いままでどおり [AdPolicy]。
class InterstitialCandidate {
  static const minStay = Duration(seconds: 20);

  /// 通りすぎただけの画面では出さず、操作の回数にも数えない
  static bool stayedEnough(Duration stay) => stay >= minStay;
}

/// 広告の履歴（SQLite の `ad_events` から作る。健康データは使わない）
class AdHistoryStats {
  const AdHistoryStats({this.interstitialsToday = 0, this.lastFullScreenAt});

  /// 今日（端末の日付）表示したインタースティシャルの数
  final int interstitialsToday;

  /// 最後に記録した全画面広告の出来事（表示・閉じた・時刻の置き直し）の時刻
  final DateTime? lastFullScreenAt;
}

/// アプリの使い方（SharedPreferences とメモリ。健康データは使わない）
class AdUsage {
  const AdUsage({
    required this.firstUseDate,
    required this.openCount,
    required this.sessionStart,
    required this.actionsToday,
    this.resumedAt,
  });

  /// 初めて使った日（この版で記録を始めた日）
  final String firstUseDate;

  /// アプリを開いた回数（起動、30 分以上離れてからの復帰）
  final int openCount;

  /// 今回の利用が始まった時刻
  final DateTime sessionStart;

  /// 今日の対象の操作の回数
  final int actionsToday;

  /// 最後にアプリに戻った時刻
  final DateTime? resumedAt;
}

/// インタースティシャルを出さない理由
enum AdBlock {
  disabled,
  firstUseDay,
  fewOpens,
  shortSession,
  fewActions,
  justResumed,
  interval,
  clockRolledBack,
  dailyLimit,
  otherFullScreenAd,
  busyScreen,
  notLoaded,

  /// 判定に時間がかかった・アプリが前面にない（画面の切り替えの後に遅れて出さない）
  tooLate,
}

/// 「今、インタースティシャルを出してよいか」（広告 SDK に依存しない判定）
class AdPolicy {
  const AdPolicy([this.config = AdPolicyConfig.standard]);

  final AdPolicyConfig config;

  /// 出してよければ null、出さない場合はその理由
  AdBlock? checkInterstitial({
    required DateTime now,
    required AdUsage usage,
    required AdHistoryStats history,
    required bool fullScreenBusy,
    required bool screenBusy,
    required bool loaded,
  }) {
    if (fullScreenBusy) return AdBlock.otherFullScreenAd;
    if (screenBusy) return AdBlock.busyScreen;
    // 時刻を戻した：ほかの条件より先に判定する（呼ぶ側が今の時刻に置き直すため）
    final last = history.lastFullScreenAt;
    if (last != null && last.isAfter(now)) return AdBlock.clockRolledBack;
    if (usage.firstUseDate == dateString(now)) return AdBlock.firstUseDay;
    if (usage.openCount < config.minOpenCount) return AdBlock.fewOpens;
    if (now.difference(usage.sessionStart) < config.minSessionTime) {
      return AdBlock.shortSession;
    }
    final resumed = usage.resumedAt;
    if (resumed != null && now.difference(resumed) < config.minSinceResume) {
      return AdBlock.justResumed;
    }
    if (usage.actionsToday < config.minActions) return AdBlock.fewActions;
    if (last != null && now.difference(last) < config.minInterval) {
      return AdBlock.interval;
    }
    if (history.interstitialsToday >= config.interstitialDailyMax) {
      return AdBlock.dailyLimit;
    }
    if (!loaded) return AdBlock.notLoaded;
    return null;
  }

  static String dateString(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// 全画面広告（リワード・インタースティシャル）を同時に 1 つだけにする
class FullScreenAdGate {
  bool _busy = false;

  bool get busy => _busy;

  /// 全画面広告の表示中か（BGM・SE を止めるため。Phase 4c）
  final showing = ValueNotifier<bool>(false);

  /// 表示を始めてよければ true（他の全画面広告の表示中は false）
  bool tryAcquire() {
    if (_busy) return false;
    _busy = true;
    showing.value = true;
    return true;
  }

  void release() {
    _busy = false;
    showing.value = false;
  }
}

/// アプリの使い方を数える（インストール日・開いた回数・今回の利用・対象の操作）
class AdUsageTracker {
  AdUsageTracker(this._prefs, {this.config = AdPolicyConfig.standard});

  final SharedPreferences _prefs;
  final AdPolicyConfig config;

  static const _firstUseKey = 'ad_first_use_date';
  static const _openCountKey = 'ad_open_count';
  static const _actionsDateKey = 'ad_actions_date';
  static const _actionsCountKey = 'ad_actions_count';

  DateTime _sessionStart = AppClock.now();
  DateTime? _resumedAt;
  DateTime? _pausedAt;

  /// アプリを起動したとき（1 回だけ）
  Future<void> onLaunch() async {
    final now = AppClock.now();
    if (_prefs.getString(_firstUseKey) == null) {
      await _prefs.setString(_firstUseKey, AdPolicy.dateString(now));
    }
    await _prefs.setInt(_openCountKey, (_prefs.getInt(_openCountKey) ?? 0) + 1);
    _sessionStart = now;
    _resumedAt = null;
  }

  void onPaused() => _pausedAt = AppClock.now();

  /// アプリに戻ったとき。長く離れていたら今回の利用を数え直す
  Future<void> onResumed() async {
    final now = AppClock.now();
    final paused = _pausedAt;
    _pausedAt = null;
    _resumedAt = now;
    if (paused == null) return;
    final away = now.difference(paused);
    if (away.isNegative || away >= config.sessionResetAfter) {
      _sessionStart = now;
      await _prefs.setInt(
        _openCountKey,
        (_prefs.getInt(_openCountKey) ?? 0) + 1,
      );
    } else {
      // 離れていた時間は今回の利用に含めない
      _sessionStart = _sessionStart.add(away);
    }
  }

  /// 対象の操作（ごはん・変身）を 1 回した
  Future<void> recordAction() async {
    final today = AdPolicy.dateString(AppClock.now());
    final count = _prefs.getString(_actionsDateKey) == today
        ? (_prefs.getInt(_actionsCountKey) ?? 0)
        : 0;
    await _prefs.setString(_actionsDateKey, today);
    await _prefs.setInt(_actionsCountKey, count + 1);
  }

  /// インタースティシャルを表示したら対象の操作の回数を 0 に戻す
  Future<void> resetActions() => _prefs.setInt(_actionsCountKey, 0);

  AdUsage get usage {
    final now = AppClock.now();
    // 端末の時刻を戻した：今回の利用は今から数え直す
    if (_sessionStart.isAfter(now)) _sessionStart = now;
    final today = AdPolicy.dateString(now);
    return AdUsage(
      firstUseDate: _prefs.getString(_firstUseKey) ?? today,
      openCount: _prefs.getInt(_openCountKey) ?? 0,
      sessionStart: _sessionStart,
      actionsToday: _prefs.getString(_actionsDateKey) == today
          ? (_prefs.getInt(_actionsCountKey) ?? 0)
          : 0,
      resumedAt: _resumedAt,
    );
  }
}
