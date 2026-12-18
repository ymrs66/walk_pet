import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_scene.dart';

void main() {
  const json = '''
{"version":1,"scenes":[
 {"species":"sanpodori","file":"sanpodori.webp","width":1536,"height":1024,"top":"#A9DEFC","bottom":"#D2DC6B","ground":0.68},
 {"species":"broken","file":"x.webp","width":0,"height":1024,"top":"#000000","bottom":"#000000"},
 {"species":"badcolor","file":"y.webp","width":10,"height":5,"top":"blue","bottom":"#000000"}
]}''';

  test('manifest を読む（壊れた行は使わない）', () {
    final m = HomeScene.parse(json);
    expect(m.keys, ['sanpodori']);
    final s = m['sanpodori']!;
    expect(s.path, 'assets/home_final/sanpodori.webp');
    expect(s.aspect, closeTo(1.5, 1e-9));
    expect(s.top, const Color(0xFFA9DEFC));
    expect(s.bottom, const Color(0xFFD2DC6B));
    expect(s.ground, 0.68);
  });

  test('manifest がなければ空（これまでの背景のまま）', () async {
    expect(HomeScene.parse('{"version":1}'), isEmpty);
  });

  Future<void> pump(WidgetTester t, String species, Map<String, HomeScene> m) =>
      t.pumpWidget(
        ProviderScope(
          overrides: [homeScenesProvider.overrideWith((ref) async => m)],
          child: MaterialApp(
            home: HomeBackground(
              speciesId: species,
              phase: DayPhase.day,
              feetY: 300,
            ),
          ),
        ),
      );

  testWidgets('絵のある種族は絵、ない種族は時間帯の背景', (t) async {
    final m = HomeScene.parse(json);
    await pump(t, 'sanpodori', m);
    await t.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(DayBackground), findsNothing);
    // 地面（上から 68%）が足もとに来る
    final box = t.getRect(find.byType(Image));
    expect(box.top + box.height * 0.68, closeTo(300, 0.5));
    // 縦横比はそのまま
    expect(box.width / box.height, closeTo(1.5, 1e-6));

    await pump(t, 'yomogi', m);
    await t.pump();
    expect(find.byType(DayBackground), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });
}
