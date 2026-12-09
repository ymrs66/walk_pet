import 'package:flutter/foundation.dart';

/// アプリ全体で使う「現在時刻」の取得口。
///
/// 本番では常に [DateTime.now] と同じ値を返す（動作は変わらない）。
/// テストでは [setForTesting] で時刻を固定・進めることができ、
/// 日付の境界・変身期限・連続記録などを再現できる。
///
/// 乱数の種として時刻を使っている箇所（セリフの選択など）は対象外。
class AppClock {
  AppClock._();

  static DateTime Function() _now = DateTime.now;

  /// 現在時刻（ローカル時刻）
  static DateTime now() => _now();

  /// テスト用：現在時刻を返す関数を差し替える
  @visibleForTesting
  static void setForTesting(DateTime Function() now) {
    _now = now;
  }

  /// テスト用：本来の [DateTime.now] に戻す
  @visibleForTesting
  static void reset() {
    _now = DateTime.now;
  }
}
