// Phase 4 の軽微な UI 修正（報告書 92）：
// - 達成記録：未発見のエリアの名前・アイコンを隠す（「？？？を 発見」）
// - なかま：文字を大きくしたときの不自然な折り返しをなくす
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/domain/achievements/achievements.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/screens/game/achievements_view.dart';
import 'package:walk_pet/presentation/screens/game/pets_screen.dart';

PetGrowth _pet(String id, String name, {bool partner = false}) => PetGrowth(
  id: id,
  speciesId: 'sanpodori',
  name: name,
  stage: GrowthStage.child,
  branch: null,
  energy: 123456,
  affinity: 40,
  stageSeen: GrowthStage.child,
  isPartner: partner,
  form: 'normal',
  createdAt: '',
);

Widget _host(
  Widget child, {
  double textScale = 1,
  List<Override> o = const [],
}) => ProviderScope(
  overrides: o,
  child: MaterialApp(
    builder: (c, w) => MediaQuery(
      data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)),
      child: w!,
    ),
    home: child,
  ),
);

void main() {
  final areaDefs = Achievements.all
      .where((a) => a.id.startsWith('area_'))
      .toList();

  group('達成記録：未発見のエリアは名前・アイコンを隠す', () {
    test('エリアの目標はすべて秘密。未達成は「？？？を 発見」・❔、達成後は本来の名前', () {
      expect(areaDefs, isNotEmpty);
      for (final d in areaDefs) {
        final area = IslandCatalog.area(d.id.substring('area_'.length));
        expect(d.secret, isTrue, reason: d.id);
        expect(d.shownTitle(achieved: false), '？？？を 発見');
        expect(d.shownTitle(achieved: false), isNot(contains(area.name)));
        expect(d.shownDescription(achieved: false), isNot(contains(area.name)));
        expect(d.shownEmoji(achieved: false), '❔');
        expect(d.shownTitle(achieved: true), d.title);
        expect(d.shownTitle(achieved: true), contains(area.name));
        expect(d.shownEmoji(achieved: true), d.emoji);
      }
    });

    test('エリア以外の目標は、未達成でもそのまま見える', () {
      for (final d in Achievements.all.where(
        (a) => !a.id.startsWith('area_'),
      )) {
        expect(d.secret, isFalse, reason: d.id);
        expect(d.shownTitle(achieved: false), d.title);
      }
    });

    testWidgets('画面：未発見のエリア名は出ず、見つけたエリアだけ名前が出る', (tester) async {
      final found = areaDefs.first;
      final foundArea = IslandCatalog.area(found.id.substring('area_'.length));
      await tester.pumpWidget(
        _host(
          const AchievementsScreen(),
          o: [
            achievementsProvider.overrideWithValue([
              AchievementRecord(
                id: found.id,
                achievedAt: '2026-12-12T10:00:00',
              ),
            ]),
            achievementFactsProvider.overrideWithValue(
              const AchievementFacts(),
            ),
          ],
        ),
      );
      await tester.pump();
      expect(find.text(found.title), findsOneWidget);
      expect(find.textContaining(foundArea.name), findsWidgets);
      for (final d in areaDefs.skip(1)) {
        final a = IslandCatalog.area(d.id.substring('area_'.length));
        expect(find.textContaining(a.name), findsNothing, reason: a.id);
      }
      expect(find.text('？？？を 発見'), findsNWidgets(areaDefs.length - 1));
    });
  });

  group('なかま：文字を大きくしたとき', () {
    Future<void> pump(WidgetTester tester, double scale) async {
      await tester.binding.setSurfaceSize(const Size(375, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _host(
          const PetsScreen(),
          textScale: scale,
          o: [
            growthSupportedProvider.overrideWithValue(true),
            petsProvider.overrideWithValue([
              _pet('a', 'ながいなまえのぴよすけ', partner: true),
              _pet('b', 'ながいなまえのこむぎ'),
            ]),
          ],
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    double buttonTop(WidgetTester tester) =>
        tester.getTopLeft(find.text('パートナーに')).dy;

    testWidgets('ふつうの大きさ：ボタンは横に並ぶ（従来どおり）', (tester) async {
      await pump(tester, 1);
      expect(tester.takeException(), isNull);
      // 本文（なかよし・そだち）より上に始まり、名前より右にある＝横に並んでいる
      final stat = tester.getTopLeft(find.textContaining('そだち').last).dy;
      expect(buttonTop(tester), lessThan(stat));
      expect(
        tester.getTopLeft(find.text('パートナーに')).dx,
        greaterThan(tester.getTopLeft(find.text('ながいなまえのこむぎ')).dx),
      );
    });

    testWidgets('2 倍：はみ出さず、ボタンは本文の下。なかよし・そだちは別々のまとまり', (tester) async {
      await pump(tester, 2);
      expect(tester.takeException(), isNull);
      // 本文（そだち）より下に置かれる
      final stat = tester.getBottomLeft(find.textContaining('そだち').last).dy;
      expect(buttonTop(tester), greaterThanOrEqualTo(stat));
      expect(find.textContaining('なかよし ♥'), findsNWidgets(2));
      expect(find.textContaining('そだち 123,456'), findsNWidgets(2));
    });
  });
}
