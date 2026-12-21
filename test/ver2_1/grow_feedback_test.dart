// Ver.2.1：ごはんで育ったときの「そだち +N」とゲージの光（報告書 171 §3、172）。
// 動きを減らす設定では、上へ動かさない・明るさを変えない
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/presentation/widgets/home/grow_feedback.dart';

void main() {
  Widget host(Widget child, {required bool still}) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: Scaffold(body: Center(child: child)),
    ),
  );

  double dy(WidgetTester t) => t
      .widget<Transform>(
        find
            .ancestor(
              of: find.byKey(const Key('grow-float')),
              matching: find.byType(Transform),
            )
            .first,
      )
      .transform
      .getTranslation()
      .y;

  for (final still in [false, true]) {
    testWidgets('そだち +N：${still ? '動きを減らす（動かさない）' : 'ふつう（上へ動いて消える）'}', (
      t,
    ) async {
      await t.pumpWidget(host(const GrowFloat(amount: 120), still: still));
      expect(find.text('そだち +120'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 700));
      expect(dy(t), still ? 0 : lessThan(-5));
      await t.pump(GrowFloat.length);
      final o = t.widget<Opacity>(
        find
            .ancestor(
              of: find.byKey(const Key('grow-float')),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(o.opacity, 0, reason: '終わると見えない');
    });

    testWidgets('ゲージの光：${still ? '動きを減らす（明るさを変えない）' : 'ふつう（光って消える）'}', (
      t,
    ) async {
      await t.pumpWidget(
        host(
          const GrowPulse(active: true, child: SizedBox(width: 100, height: 8)),
          still: still,
        ),
      );
      double glow() {
        final d = t.widget<DecoratedBox>(find.byKey(const Key('grow-pulse')));
        final s = (d.decoration as BoxDecoration).boxShadow!;
        return s.isEmpty ? 0 : s.single.blurRadius;
      }

      await t.pump(const Duration(milliseconds: 150));
      final a = glow();
      await t.pump(const Duration(milliseconds: 450));
      final b = glow();
      if (still) {
        expect(a, b, reason: '明るさが変わらない');
        expect(a, greaterThan(0), reason: 'ふちは出る');
      } else {
        expect(b, greaterThan(a), reason: '明るくなっていく');
      }
      await t.pump(GrowPulse.length);
      expect(glow(), 0, reason: '終わると消える');
    });
  }

  testWidgets('active でなければ、何も足さない', (t) async {
    await t.pumpWidget(
      host(
        const GrowPulse(active: false, child: SizedBox(width: 100, height: 8)),
        still: false,
      ),
    );
    expect(find.byKey(const Key('grow-pulse')), findsNothing);
  });
}
