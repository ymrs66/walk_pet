import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/clock.dart';
import '../../data/store/game_store.dart';
import 'ad_policy.dart';

/// 全画面広告を表示した結果
enum FullScreenShowResult { dismissed, failed, notReady }

/// インタースティシャルを読み込み・表示する部分（広告 SDK。テストでは差し替える）
abstract class InterstitialShower {
  bool get isReady;

  /// 表示する。表示が始まったら [onShowed]。閉じた・失敗したら結果を返す
  Future<FullScreenShowResult> show({required VoidCallback onShowed});
}

/// インタースティシャルを出すかを決めて出す（報告書59 §1）。
///
/// - 判定は [AdPolicy]。履歴は保存先（SQLite の `ad_events`）。健康データは使わない。
/// - **画面の切り替えを待たせない**：呼ぶ側は結果を待たずに画面を切り替えてよい。
/// - 旧データのモード（SQLite でない）では出さない（履歴を残せないため）。
class InterstitialController {
  InterstitialController({
    required this.store,
    required this.tracker,
    required this.gate,
    required this.shower,
    this.policy = const AdPolicy(),
    String Function()? newSessionId,
  }) : _newSessionId = newSessionId ?? _randomId;

  final GameStore store;
  final AdUsageTracker tracker;
  final FullScreenAdGate gate;

  /// null のときは出さない（広告を使わない・本番 ID が未設定）
  final InterstitialShower? shower;
  final AdPolicy policy;
  final String Function() _newSessionId;

  static String _randomId() {
    final r = math.Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  /// 対象の操作（ごはん・変身）をした
  Future<void> recordAction() => tracker.recordAction();

  /// 出してよければ出す。出さなかった理由（出したら null）を返す。
  ///
  /// [canStillShow] は表示の直前に確かめる（アプリが前面にあるかなど）。
  Future<AdBlock?> maybeShow({
    required String placement,
    bool screenBusy = false,
    bool Function()? canStillShow,
  }) async {
    final elapsed = Stopwatch()..start();
    final s = shower;
    if (s == null || !store.usesDatabase) return AdBlock.disabled;
    final now = AppClock.now();
    final block = policy.checkInterstitial(
      now: now,
      usage: tracker.usage,
      history: await store.adHistoryStats(),
      fullScreenBusy: gate.busy,
      screenBusy: screenBusy,
      loaded: s.isReady,
    );
    if (block == AdBlock.clockRolledBack) {
      // 端末の時刻が前回の表示より前：今の時刻に置き直し、そこから間隔を空ける
      await store.recordAdEvent(
        format: 'interstitial',
        placement: placement,
        event: 'clock_reset',
      );
    }
    if (block != null) {
      debugPrint('[Interstitial] 出さない: ${block.name}');
      return block;
    }
    // 画面の切り替えから時間がたった・アプリが前面にない → 遅れて突然出さない
    if (elapsed.elapsed > policy.config.maxShowDelay ||
        !(canStillShow?.call() ?? true)) {
      debugPrint('[Interstitial] 出さない: tooLate');
      return AdBlock.tooLate;
    }
    if (!gate.tryAcquire()) return AdBlock.otherFullScreenAd;
    final sessionId = _newSessionId();
    try {
      final result = await s.show(
        onShowed: () {
          unawaited(
            store.recordAdEvent(
              sessionId: sessionId,
              format: 'interstitial',
              placement: placement,
              event: 'shown',
            ),
          );
          unawaited(tracker.resetActions());
        },
      );
      await store.recordAdEvent(
        sessionId: sessionId,
        format: 'interstitial',
        placement: placement,
        event: switch (result) {
          FullScreenShowResult.dismissed => 'dismissed',
          FullScreenShowResult.failed => 'failed',
          FullScreenShowResult.notReady => 'not_ready',
        },
      );
      return result == FullScreenShowResult.dismissed
          ? null
          : AdBlock.notLoaded;
    } finally {
      gate.release();
    }
  }
}
