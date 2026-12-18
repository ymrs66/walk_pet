import 'package:flutter/foundation.dart';

import '../../core/clock.dart';

/// 同期を始めたきっかけ
enum SyncReason {
  /// アプリの起動（ホーム画面の表示）
  launch,

  /// バックグラウンドからの復帰
  resume,

  /// 手動（「もう一度確認」、権限の許可直後など）
  manual,
}

/// 1回の同期の結果（画面の表示に使う最小限の情報）
class SyncOutcome {
  /// 30秒ルールなどで同期を省略した
  final bool skipped;

  /// 歩数の取得に成功した（権限なし・取得失敗・例外は false）
  final bool succeeded;

  /// アプリが裏へ回ったために、反映せずに終わった（Phase 6-5）
  final bool interrupted;

  /// 同期した日（yyyy-MM-dd）。省略した場合は前回の日
  final String? date;

  /// 画面に渡す追加の値（変身解除・連続ボーナスなど）
  final Object? payload;

  const SyncOutcome({
    required this.skipped,
    required this.succeeded,
    this.interrupted = false,
    this.date,
    this.payload,
  });
}

/// 歩数の同期を1か所にまとめ、同時に実行しないようにする（Phase 1a 手順5、R5 の修正）。
///
/// - 実行中に別のきっかけで呼ばれたら、新しく始めずに**実行中の同期の結果を待つ**。
/// - 復帰（[SyncReason.resume]）のときだけ、前回の同期から [resumeSkipWindow] 以内なら省略する。
///   ただし次の場合は省略しない：
///   - 前回の同期が失敗した（権限なし・取得失敗・例外）
///   - 前回の同期から日付が変わった
///   - まだ一度も同期していない
/// - 同期の処理（[run]）が例外を投げても、次回は普通に実行できる（例外は呼び出し元に返す）。
///
/// Riverpod には依存させず、実際の処理は [run] として外から渡す（テストしやすくするため）。
class StepSyncCoordinator {
  StepSyncCoordinator({
    required this.run,
    this.resumeSkipWindow = const Duration(seconds: 30),
  });

  /// 実際の同期処理
  final Future<SyncOutcome> Function(SyncReason reason) run;

  final Duration resumeSkipWindow;

  Future<SyncOutcome>? _inFlight;
  DateTime? _lastFinishedAt;
  String? _lastDate;
  bool _lastSucceeded = false;

  /// 実行中かどうか
  bool get isSyncing => _inFlight != null;

  /// 同期する（実行中なら、その結果を待つ）
  Future<SyncOutcome> sync(SyncReason reason) {
    final running = _inFlight;
    if (running != null) {
      debugPrint('[StepSync] $reason: 実行中の同期を待つ');
      // 裏へ回って反映できずに終わったら、戻ってきた今もう一度
      return running.then((o) => o.interrupted ? sync(reason) : o);
    }
    if (reason == SyncReason.resume && _canSkipResume()) {
      debugPrint('[StepSync] resume: 前回から${resumeSkipWindow.inSeconds}秒以内のため省略');
      return Future.value(SyncOutcome(
          skipped: true, succeeded: _lastSucceeded, date: _lastDate));
    }
    final future = _runOnce(reason);
    _inFlight = future;
    return future;
  }

  Future<SyncOutcome> _runOnce(SyncReason reason) async {
    try {
      final outcome = await run(reason);
      _lastSucceeded = outcome.succeeded;
      _lastDate = outcome.date;
      return outcome;
    } catch (e) {
      _lastSucceeded = false;
      rethrow;
    } finally {
      _lastFinishedAt = AppClock.now();
      _inFlight = null;
    }
  }

  bool _canSkipResume() {
    final last = _lastFinishedAt;
    if (last == null || !_lastSucceeded) return false;
    final now = AppClock.now();
    if (_lastDate != dateString(now)) return false;
    final elapsed = now.difference(last);
    // 端末の時刻が戻った（elapsed がマイナス）ときは省略しない
    return !elapsed.isNegative && elapsed < resumeSkipWindow;
  }

  /// yyyy-MM-dd
  static String dateString(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
