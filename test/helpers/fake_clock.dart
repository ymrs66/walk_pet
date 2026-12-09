import 'package:walk_pet/core/clock.dart';

/// テスト用の時計。[install] で AppClock に差し込み、[uninstall] で戻す。
///
/// 例:
/// ```dart
/// final clock = FakeClock(DateTime(2026, 12, 9, 23, 59));
/// clock.install();
/// addTearDown(clock.uninstall);
/// clock.advance(const Duration(minutes: 2)); // 日付が変わる
/// ```
class FakeClock {
  DateTime _now;

  FakeClock(DateTime initial) : _now = initial;

  DateTime get now => _now;

  void install() => AppClock.setForTesting(() => _now);

  void uninstall() => AppClock.reset();

  /// 指定時刻に移動（過去に戻すことも可能 = 端末時刻の変更を再現）
  void setTo(DateTime value) => _now = value;

  void advance(Duration d) => _now = _now.add(d);

  /// 翌日の同じ時刻へ
  void nextDay() => advance(const Duration(days: 1));
}

/// yyyy-MM-dd（アプリ内の日付文字列と同じ形式）
String ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
