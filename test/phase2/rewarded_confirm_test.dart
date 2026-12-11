import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/presentation/widgets/home/home_dialogs.dart';

/// 動画広告の前の確認（Phase 4）：「動画を見る」のときだけ広告に進む
void main() {
  Future<bool?> open(WidgetTester tester, String key) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await confirmRewardedAd(
              context,
              remaining: 2,
              description: '最後まで見ると きのみ のどれか1つ',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('動画を見て食材をもらう？'), findsOneWidget);
    expect(find.text('きょうの残り：2回'), findsOneWidget);
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('キャンセルなら広告に進まない', (tester) async {
    expect(await open(tester, 'rewarded-cancel'), isFalse);
  });

  testWidgets('「動画を見る」で進む', (tester) async {
    expect(await open(tester, 'rewarded-watch'), isTrue);
  });
}
