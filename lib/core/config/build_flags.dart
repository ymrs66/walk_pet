import 'package:flutter/foundation.dart';

/// ビルドの種類（コンパイル時に決まる）
///
/// 内部テスト版（TestFlight のプレイテスト用）だけ、ビルド時に
/// `--dart-define=WALKPET_INTERNAL_TEST=true` を付ける。
/// - 開発メニュー（開発用データ）が使える
/// - 広告は必ず Google 公式のテスト広告
///
/// 何も付けない本番ビルド（ストア提出用）では、どちらも無効。
class BuildFlags {
  static const bool internalTest = bool.fromEnvironment(
    'WALKPET_INTERNAL_TEST',
  );

  /// 開発メニュー・開発用データが使えるか（デバッグビルド または 内部テスト版）
  static bool get devTools => kDebugMode || internalTest;

  /// 広告の同意（UMP）を「欧州にいる」ことにして確かめる。
  /// デバッグビルド・内部テスト版に `--dart-define=WALKPET_CONSENT_TEST=eea` を付けたときだけ
  static bool get consentTestEea =>
      devTools &&
      const String.fromEnvironment('WALKPET_CONSENT_TEST') == 'eea';

  /// 同じく「同意のいらない地域にいる」ことにする（`=other`）
  static bool get consentTestOther =>
      devTools &&
      const String.fromEnvironment('WALKPET_CONSENT_TEST') == 'other';
}
