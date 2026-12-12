// Phase 4l：遊び方・ヘルプ（報告書 97）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/domain/help/help_topics.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/items/special_items.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/presentation/providers/hint_provider.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/help/help_screen.dart';
import 'package:walk_pet/presentation/screens/help/help_widgets.dart';
import 'package:walk_pet/presentation/screens/island/island_screen.dart';
import 'package:walk_pet/presentation/widgets/home/home_dialogs.dart';

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: MaterialApp(home: child),
    ),
  );

  String textOf(HelpTopic t) =>
      [t.title, t.lead, ...t.points, t.hint ?? ''].join('\n');

  test('指示された項目がそろっている・ID は重ならない', () {
    final ids = HelpTopics.all(isIOS: true).map((t) => t.id).toList();
    expect(ids.toSet().length, ids.length);
    expect(
      ids,
      containsAll([
        'steps',
        'growth',
        'affinity',
        'food',
        'island',
        'residents',
        'rest_ticket',
        'goals',
        'items',
        'steps_trouble',
      ]),
    );
  });

  test('ネタバレをしない：公開前の種族・まだ見ていないエリアの名前を書かない', () {
    for (final ios in [true, false]) {
      final text = HelpTopics.all(isIOS: ios).map(textOf).join('\n');
      for (final s in SpeciesCatalog.all) {
        expect(text, isNot(contains(s.name)), reason: s.name);
      }
      for (final a in IslandCatalog.areas) {
        expect(text, isNot(contains(a.name)), reason: a.name);
      }
    }
  });

  test('OS に合わせた案内だけを出す', () {
    final ios = textOf(HelpTopics.stepsTrouble(isIOS: true));
    final android = textOf(HelpTopics.stepsTrouble(isIOS: false));
    expect(ios, contains('「ヘルスケア」'));
    expect(ios, isNot(contains('ヘルスコネクト')));
    expect(android, contains('ヘルスコネクト'));
    expect(android, isNot(contains('「ヘルスケア」')));
  });

  test('どうぐの説明は、どうぐの一覧から作る（二重に書かない）', () {
    final text = textOf(HelpTopics.items);
    for (final i in SpecialItems.all) {
      expect(text, contains(i.description));
    }
  });

  for (final size in const [Size(320, 568), Size(390, 844)]) {
    testWidgets('ヘルプ画面：全部開いてもはみ出さない（${size.width.toInt()}・文字 1.6 倍）', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, const HelpScreen());
      for (final t in HelpTopics.all(isIOS: false)) {
        final tile = find.byKey(Key('help-${t.id}'));
        await tester.scrollUntilVisible(
          tile,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        await tester.tap(find.text(t.title));
        await tester.pumpAndSettle();
        expect(find.text(t.lead), findsOneWidget);
        await tester.tap(find.text(t.title));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('はじめてのヒント：わかったを押すまで出て、押したら次からは出ない', (tester) async {
    final body = Scaffold(body: FirstHint(topic: HelpTopics.food));
    await pump(tester, body);
    expect(find.text(HelpTopics.food.hint!), findsOneWidget);
    await tester.tap(find.byKey(const Key('hint-ok-food')));
    await tester.pumpAndSettle();
    expect(find.text(HelpTopics.food.hint!), findsNothing);
    // アプリを開きなおしても出ない
    await tester.pumpWidget(const SizedBox());
    await pump(tester, body);
    expect(find.text(HelpTopics.food.hint!), findsNothing);
    // もう一度出す
    final c = ProviderScope.containerOf(tester.element(find.byType(FirstHint)));
    await c.read(hintsProvider.notifier).reset();
    await tester.pumpAndSettle();
    expect(find.text(HelpTopics.food.hint!), findsOneWidget);
  });

  testWidgets('おやすみ券・住人の説明は、ヘルプと同じ文章', (tester) async {
    await pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Column(
            children: [
              TextButton(
                onPressed: () => showRestTicketHelp(context, tickets: 2),
                child: const Text('a'),
              ),
              TextButton(
                onPressed: () => showResidentHelp(context),
                child: const Text('b'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('a'));
    await tester.pumpAndSettle();
    expect(find.text(HelpTopics.restTicket.lead), findsOneWidget);
    expect(find.text('いま持っている券：2枚'), findsOneWidget);
    await tester.tap(find.text('わかった'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('b'));
    await tester.pumpAndSettle();
    expect(find.text(HelpTopics.residents.lead), findsOneWidget);
  });
}
