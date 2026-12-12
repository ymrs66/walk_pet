import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/core/config/ad_config.dart';

void main() {
  group('AdConfig（テスト広告の切替）', () {
    test('Release 以外のビルドでは常にテスト広告を使う', () {
      expect(AdConfig.useTestAds, isTrue);
    });

    test('テスト広告時は Google 公式テストIDを返す（本番IDを使わない）', () {
      const googleTestPublisher = 'ca-app-pub-3940256099942544/';
      expect(AdConfig.bannerAdUnitId, startsWith(googleTestPublisher));
      expect(AdConfig.rewardAdUnitId, startsWith(googleTestPublisher));
    });

    test('登録済みテスト端末：何も付けなければ空。区切り・空白があっても読める', () {
      expect(AdConfig.testDeviceIds, isEmpty);
      expect(AdConfig.parseTestDevices(' AAA, BBB ,,'), ['AAA', 'BBB']);
    });

    test('テスト広告になる条件：本番広告は「何も付けない Release」だけ', () {
      for (final define in [false, true]) {
        for (final internal in [false, true]) {
          for (final release in [false, true]) {
            expect(
              AdConfig.resolveTestAds(
                define: define,
                internalTest: internal,
                release: release,
              ),
              !(release && !define && !internal),
              reason: 'USE_TEST_ADS=$define 内部テスト=$internal Release=$release',
            );
          }
        }
      }
    });

    test('本番 ID：OS・形式ごとに決まったもの（取り違え・重複・他アプリの混入がない）', () {
      String id(AdFormat f, bool ios) =>
          AdConfig.unitId(f, isIOS: ios, test: false);
      const pub = 'ca-app-pub-7942729921826461';
      expect(id(AdFormat.banner, true), '$pub/8037537268');
      expect(id(AdFormat.rewarded, true), '$pub/1336397545');
      expect(id(AdFormat.interstitial, true), '$pub/3155692971');
      expect(id(AdFormat.banner, false), '$pub/2943738047');
      expect(id(AdFormat.rewarded, false), '$pub/1712761860');
      expect(id(AdFormat.interstitial, false), '$pub/9637340846');
    });

    test('テスト広告のときは、どの OS・形式でも公式のテスト ID だけ', () {
      for (final f in AdFormat.values) {
        for (final ios in [false, true]) {
          expect(
            AdConfig.unitId(f, isIOS: ios, test: true),
            startsWith('ca-app-pub-3940256099942544/'),
          );
        }
      }
    });
  });
}
