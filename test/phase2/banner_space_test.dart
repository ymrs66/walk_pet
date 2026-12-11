// Phase 2：バナーは読み込む前から同じ高さの場所を取る（読み込んだ瞬間に上のボタンがずれて、
// 広告を押し間違えないように）。広告を要求しないときは場所を取らない。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/core/config/ad_config.dart';
import 'package:walk_pet/presentation/widgets/ads/anchored_banner_ad.dart';

import '../helpers/test_harness.dart';

void main() {
  Future<double> heightOf(WidgetTester tester, {required bool enabled}) async {
    mockAdsPlatformChannel();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: AnchoredBannerAd(enabled: enabled),
        ),
      ),
    );
    await tester.pump();
    return tester.getSize(find.byType(AnchoredBannerAd)).height;
  }

  testWidgets('読み込む前：ふつうのバナーの高さ＋余白の場所を取っておく', (tester) async {
    expect(AdConfig.adsEnabled, isTrue, reason: 'テストは広告が有効な設定');
    final h = await heightOf(tester, enabled: true);
    expect(h, greaterThanOrEqualTo(50 + AnchoredBannerAd.gap));
    expect(find.byType(Divider), findsOneWidget);
  });

  testWidgets('広告を要求しない（同意なし・他の画面の下）：場所を取らない', (tester) async {
    expect(await heightOf(tester, enabled: false), 0);
  });
}
