import '../../core/clock.dart';
import '../models/step_state.dart';
import '../models/health_permission_status.dart';
import '../datasources/health_datasource.dart';

/// 歩数データ取得の抽象クラス
abstract class HealthRepository {
  /// 今日の歩数を取得。[StepState.date] は取得を始めた日
  Future<StepState> getTodaySteps();

  /// [start]〜[end] の歩数（タイムゾーンが変わった日の取り直し用）。**取得に失敗したら null**（0 歩と区別する）
  Future<int?> getStepsInRange(DateTime start, DateTime end);

  /// 健康データへのアクセス許可をリクエスト
  Future<HealthPermissionStatus> requestPermission();

  /// 現在の権限状態を確認 (権限要求なし)
  Future<HealthPermissionStatus> checkPermissionStatus();

  /// Android: Health Connect をインストール
  Future<bool> installHealthConnect();

  /// Android: Health Connect を開く
  Future<bool> openHealthConnect();

  /// Android: アプリ設定を開く (permanentlyDenied 時)
  Future<bool> openAppSettings();
}

// =============================================================
// 実機用: HealthKit / Health Connect から歩数を取得
// =============================================================

/// 実機の歩数を取得するリポジトリ
class RealHealthRepository implements HealthRepository {
  final HealthDatasource _datasource;

  RealHealthRepository(this._datasource);

  @override
  Future<StepState> getTodaySteps() async {
    // 日付と取得する区間は、取得を**始めたとき**の時刻で決める（取得中に 0 時をまたいでも、
    // 前の日の歩数に今日の日付を付けない。Phase 6-5）
    final now = AppClock.now();
    final steps = await _datasource.getTotalStepsInRange(
      DateTime(now.year, now.month, now.day),
      now,
    );
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return StepState(
      date: dateStr,
      steps: steps ?? 0,
      loadFailed: steps == null,
    );
  }

  @override
  Future<int?> getStepsInRange(DateTime start, DateTime end) =>
      _datasource.getTotalStepsInRange(start, end);

  @override
  Future<HealthPermissionStatus> requestPermission() async {
    return _datasource.requestStepPermission();
  }

  @override
  Future<HealthPermissionStatus> checkPermissionStatus() async {
    return _datasource.checkStepPermission();
  }

  @override
  Future<bool> installHealthConnect() async {
    return _datasource.installHealthConnect();
  }

  @override
  Future<bool> openHealthConnect() async {
    return _datasource.openHealthConnect();
  }

  @override
  Future<bool> openAppSettings() async {
    return _datasource.openAppSettingsPage();
  }
}

// =============================================================
// テスト用: ダミー歩数を返す実装
// =============================================================

/// Step1互換: ダミー歩数を返す実装
class DummyHealthRepository implements HealthRepository {
  final int dummySteps;

  DummyHealthRepository({required this.dummySteps});

  @override
  Future<StepState> getTodaySteps() async {
    final now = AppClock.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return StepState(date: dateStr, steps: dummySteps);
  }

  @override
  Future<int?> getStepsInRange(DateTime start, DateTime end) async => dummySteps;

  @override
  Future<HealthPermissionStatus> requestPermission() async {
    return HealthPermissionStatus.granted;
  }

  @override
  Future<HealthPermissionStatus> checkPermissionStatus() async {
    return HealthPermissionStatus.granted;
  }

  @override
  Future<bool> installHealthConnect() async => false;

  @override
  Future<bool> openHealthConnect() async => false;

  @override
  Future<bool> openAppSettings() async => false;
}
