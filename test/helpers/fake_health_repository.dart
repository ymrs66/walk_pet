import 'dart:async';

import 'package:walk_pet/core/clock.dart';
import 'package:walk_pet/data/models/health_permission_status.dart';
import 'package:walk_pet/data/models/step_state.dart';
import 'package:walk_pet/data/repositories/health_repository.dart';

/// 歩数取得の結果の種類
enum FakeStepOutcome {
  /// 取得成功（指定した歩数）
  success,

  /// 取得失敗（RealHealthRepository と同じく steps=0, loadFailed=true）
  failure,
}

/// テスト用の HealthRepository。
///
/// - 歩数の成功・失敗・0歩・遅延を再現できる
/// - 権限状態を自由に設定できる
/// - 呼び出し回数を記録する（並行実行の検証用）
///
/// 日付は AppClock から取るため、FakeClock と組み合わせると日付変更も再現できる。
class FakeHealthRepository implements HealthRepository {
  FakeHealthRepository({
    this.steps = 0,
    this.outcome = FakeStepOutcome.success,
    this.delay = Duration.zero,
    this.permissionStatus = HealthPermissionStatus.granted,
    HealthPermissionStatus? requestResult,
  }) : requestResult = requestResult ?? permissionStatus;

  /// 次回以降に返す歩数
  int steps;

  /// 次回以降の結果
  FakeStepOutcome outcome;

  /// 応答までの遅延（遅い Health API を再現）
  Duration delay;

  /// checkPermissionStatus() が返す値
  HealthPermissionStatus permissionStatus;

  /// requestPermission() が返す値（返した後 permissionStatus も更新）
  HealthPermissionStatus requestResult;

  /// 1回だけ使う結果の予約（先頭から順に消費。空なら steps/outcome を使う）
  final List<({FakeStepOutcome outcome, int steps})> _queue = [];

  /// 日付ごとの歩数（ヘルスケアに記録されている値）。今日の取得に成功すると、その日の値が更新される。
  /// 過去の日を取り直す（[getStepsInRange]）と、ここの値を返す（なければ 0 歩）。
  final Map<String, int> history = {};

  /// 取り直しで失敗させる日付
  final Set<String> failingDates = {};

  /// 取り直しの呼び出しの記録（日付）
  final List<String> rangeCalls = [];

  int getTodayStepsCalls = 0;
  int checkPermissionCalls = 0;
  int requestPermissionCalls = 0;

  /// 実行中の getTodaySteps の数（並行実行の検出用）
  int inFlight = 0;
  int maxConcurrent = 0;

  /// 次の1回分の結果を予約する
  void enqueue(FakeStepOutcome outcome, {int steps = 0}) =>
      _queue.add((outcome: outcome, steps: steps));

  void setSuccess(int value) {
    outcome = FakeStepOutcome.success;
    steps = value;
  }

  void setFailure() => outcome = FakeStepOutcome.failure;

  @override
  Future<StepState> getTodaySteps() async {
    getTodayStepsCalls++;
    inFlight++;
    if (inFlight > maxConcurrent) maxConcurrent = inFlight;
    try {
      final now = AppClock.now();
      final date = _ymd(now);
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }
      final next = _queue.isNotEmpty
          ? _queue.removeAt(0)
          : (outcome: outcome, steps: steps);
      switch (next.outcome) {
        case FakeStepOutcome.success:
          history[date] = next.steps;
          return StepState(date: date, steps: next.steps);
        case FakeStepOutcome.failure:
          return StepState(date: date, steps: 0, loadFailed: true);
      }
    } finally {
      inFlight--;
    }
  }

  @override
  Future<int?> getStepsInRange(DateTime start, DateTime end) async {
    final date = _ymd(start);
    rangeCalls.add(date);
    if (failingDates.contains(date)) return null;
    return history[date] ?? 0;
  }

  @override
  Future<HealthPermissionStatus> checkPermissionStatus() async {
    checkPermissionCalls++;
    return permissionStatus;
  }

  @override
  Future<HealthPermissionStatus> requestPermission() async {
    requestPermissionCalls++;
    permissionStatus = requestResult;
    return requestResult;
  }

  @override
  Future<bool> installHealthConnect() async => false;

  @override
  Future<bool> openHealthConnect() async => false;

  @override
  Future<bool> openAppSettings() async => false;

  static String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
