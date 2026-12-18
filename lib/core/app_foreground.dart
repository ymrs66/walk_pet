import 'package:flutter/widgets.dart';

/// アプリが画面に出ているか（Phase 6-5）。歩数をゲームに反映するのは、出ているときだけ。
///
/// 許可の画面・通知センターなどが重なっている間（inactive）は、アプリも見えているので true。
class AppForeground {
  AppForeground._();

  static bool Function() _now = _fromBinding;

  static bool now() => _now();

  static bool _fromBinding() => isForeground(_lifecycle());

  static AppLifecycleState? _lifecycle() {
    try {
      return WidgetsBinding.instance.lifecycleState;
    } catch (_) {
      return null; // 画面のないテスト
    }
  }

  @visibleForTesting
  static bool isForeground(AppLifecycleState? s) =>
      s == null ||
      s == AppLifecycleState.resumed ||
      s == AppLifecycleState.inactive;

  /// テスト用：画面に出ているかを差し替える
  @visibleForTesting
  static void setForTesting(bool Function() now) => _now = now;

  @visibleForTesting
  static void reset() => _now = _fromBinding;
}
