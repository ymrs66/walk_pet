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
  });
}
