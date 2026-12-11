// Phase 3 簡易版：島の画面。霧の下のエリアは名前を出さない・発見の演出は 1 回にまとめる・
// 小さい画面でもはみ出さない。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/island/island_screen.dart';

import '../helpers/test_harness.dart';

void main() {
  const partner = PetGrowth(
    id: 'a',
    speciesId: 'sanpodori',
    name: 'ぴよすけ',
    stage: GrowthStage.adult,
    branch: 'genki',
    energy: 120000,
    affinity: 0,
    stageSeen: GrowthStage.adult,
    isPartner: true,
    form: 'normal',
    createdAt: '',
  );
  const resident = PetGrowth(
    id: 'b',
    speciesId: 'arukinoko',
    name: 'しめじろう',
    stage: GrowthStage.adult,
    branch: null,
    energy: 120000,
    affinity: 0,
    stageSeen: GrowthStage.adult,
    isPartner: false,
    form: 'normal',
    createdAt: '',
  );

  Future<void> pump(
    WidgetTester tester,
    IslandState island, {
    Size size = const Size(390, 700),
    double scale = 1,
  }) async {
    final prefs = await preparePrefs({'onboarding_completed': true});
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          islandProvider.overrideWithValue(island),
          petsProvider.overrideWithValue(const [partner, resident]),
        ],
        child: MaterialApp(
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(
              c,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const IslandScreen(active: true),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('最初：草原だけ名前が見え、ほかは「？」。次の発見までの残りを出す', (tester) async {
    await pump(tester, const IslandState(points: 32600));
    expect(find.text('はじまりの草原'), findsOneWidget);
    for (final a in IslandCatalog.areas.skip(1)) {
      expect(find.text(a.name), findsNothing, reason: '霧の下の名前は出さない');
    }
    expect(find.text('？'), findsNWidgets(5));
    expect(find.textContaining('次の発見まで あと17,400ポイント'), findsOneWidget);
    expect(find.text('見つけた場所 1／6'), findsOneWidget);
  });

  testWidgets('霧の場所をタップ：くわしいことは出さない', (tester) async {
    await pump(tester, const IslandState(points: 0));
    await tester.tap(find.text('？').first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('霧につつまれています'), findsOneWidget);
    expect(find.text('見つかる物'), findsNothing);
  });

  testWidgets('2 つ同時に開いた：演出は 1 回にまとめ、終わったら名前が見える', (tester) async {
    await pump(
      tester,
      const IslandState(
        points: 160000,
        unlocked: {'meadow', 'forest', 'river'},
        unseen: ['forest', 'river'],
      ),
    );
    await tester.pump();
    expect(islandRevealShowing.value, isTrue, reason: '演出中は全画面広告を出さない印');
    await tester.pump(const Duration(milliseconds: 2700));
    expect(find.text('2つの場所を見つけた！'), findsOneWidget);
    expect(find.text('きのこの森・せせらぎ川'), findsOneWidget);
    await tester.tap(find.text('タップでとじる'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('2つの場所を見つけた！'), findsNothing, reason: 'もう一度は出さない');
    expect(islandRevealShowing.value, isFalse);
    expect(find.text('きのこの森'), findsOneWidget);
    expect(find.text('せせらぎ川'), findsOneWidget);
  });

  for (final c in [(const Size(320, 480), 1.0), (const Size(360, 560), 1.3)]) {
    testWidgets(
      '小さい画面 ${c.$1.width.toInt()}×${c.$1.height.toInt()} 文字${(c.$2 * 100).toInt()}%：はみ出さない',
      (tester) async {
        await pump(
          tester,
          IslandState(
            points: 1000000,
            unlocked: {for (final a in IslandCatalog.areas) a.id},
          ),
          size: c.$1,
          scale: c.$2,
        );
        expect(tester.takeException(), isNull);
        expect(find.textContaining('島をぜんぶ見つけた'), findsOneWidget);
      },
    );
  }
}
