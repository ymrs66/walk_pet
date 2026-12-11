import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/core/config/ad_config.dart';
import 'package:walk_pet/core/config/build_flags.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';

/// 内部テスト版の設定（報告書80）。
///
/// ふだんの `flutter test` は設定なし（本番と同じ）で動く。内部テスト版の動きは
/// `flutter test --dart-define=WALKPET_INTERNAL_TEST=true test/build_flags_test.dart`
/// で確認する（同じテストが、設定に応じて期待値を切り替える）。
void main() {
  const internal = bool.fromEnvironment('WALKPET_INTERNAL_TEST');

  test('設定の値がビルドの指定どおり', () {
    expect(BuildFlags.internalTest, internal);
  });

  test('内部テスト版は必ずテスト広告（Google 公式のテスト ID）', () {
    if (!internal) return;
    expect(AdConfig.useTestAds, isTrue);
    const google = 'ca-app-pub-3940256099942544/';
    expect(AdConfig.bannerAdUnitId, startsWith(google));
    expect(AdConfig.rewardAdUnitId, startsWith(google));
    expect(AdConfig.interstitialAdUnitId, startsWith(google));
  });

  test('開発メニューはデバッグビルドか内部テスト版だけ（テストはデバッグ扱い）', () {
    expect(BuildFlags.devTools, isTrue);
    expect(DevTools.enabled, isTrue);
  });
}
