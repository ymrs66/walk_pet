// Ver.2.1：ごはんで育ったときの「そだち +N」とゲージの光（報告書 171 §3、172）。
// 動きを減らす設定では、上へ動かさない・明るさを変えない
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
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

  group('置き場所：画面からはみ出さない（ペットの大きさ・画面の幅・文字の大きさにかかわらず）', () {
    for (final (w, text, pet) in [
      (390.0, 1.0, 120.0), // ふつう
      (320.0, 1.0, 200.0), // 狭い画面・大きいペット（右へ押し出される）
      (320.0, 2.0, 200.0), // 狭い画面・文字 2 倍
      (200.0, 3.0, 160.0), // 札が画面より広い（縮める）
    ]) {
      testWidgets('幅 $w・文字 $text 倍・ペット $pet', (t) async {
        await t.binding.setSurfaceSize(Size(w, 400));
        addTearDown(() => t.binding.setSurfaceSize(null));
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(w, 400),
                disableAnimations: true,
                textScaler: TextScaler.linear(text),
              ),
              child: Scaffold(
                body: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomSingleChildLayout(
                        delegate: GrowFloatLayout(
                          rightOfCenter: pet * 0.5 + 56,
                          bottom: pet * 0.55,
                        ),
                        child: const GrowFloat(amount: 500),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 600));
        final r = t.getRect(find.byKey(const Key('grow-float')));
        expect(r.left, greaterThanOrEqualTo(0));
        expect(r.right, lessThanOrEqualTo(w));
        expect(r.top, greaterThanOrEqualTo(0));
        // 文字は切らない（1 行のまま全部ある・箱からはみ出して描かれない）
        expect(find.text('そだち +500'), findsOneWidget);
        final p = t.renderObject<RenderParagraph>(
          find.byKey(const Key('grow-float')),
        );
        expect(
          p.getMaxIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(p.size.width + 0.5),
        );
      });
    }

    test('はみ出さないときは、ペットの右に置く', () {
      const d = GrowFloatLayout(rightOfCenter: 100, bottom: 50);
      final o = d.getPositionForChild(const Size(400, 300), const Size(80, 24));
      expect(o, const Offset(200 + 100 - 40, 300 - 50 - 24));
    });

    test('右へはみ出すときは、右端の内側へ寄せる', () {
      const d = GrowFloatLayout(rightOfCenter: 300, bottom: 50);
      final o = d.getPositionForChild(
        const Size(320, 300),
        const Size(120, 24),
      );
      expect(o.dx, 320 - 120 - 4);
    });
  });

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
