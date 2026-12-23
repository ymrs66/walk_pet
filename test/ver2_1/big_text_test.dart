// Ver.2.1：文字を大きくしても、名前や説明が途中で切れない（報告書 182）。
// iPhone のいちばん大きい文字は約 3.1 倍、Android は 2 倍。
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/collection/collection.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/items/special_items.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/services/ads_bootstrap_service.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/screens/game/zukan_screen.dart';
import 'package:walk_pet/presentation/screens/inventory_screen.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import '../phase4/audio_service_test.dart' show FakeAudioBackend;

const longName = 'もふもふだいふくまる';

void main() {
  late ProviderContainer c;
  DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;

  Future<void> settle(WidgetTester t, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(
    WidgetTester t, {
    required Widget home,
    required Size size,
    required double text,
    bool reveal = false,
    Future<void> Function()? before,
  }) async {
    mockAdsPlatformChannel();
    final clock = FakeClock(DateTime(2026, 12, 21, 10))..install();
    addTearDown(clock.uninstall);
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.runAsync(() async {
      c = await createDbContainer(
        prefs: await preparePrefs({
          'onboarding_completed': true,
          'intro_shown': true,
          'hints_seen': ['partner', 'egg_care'],
        }),
        health: FakeHealthRepository(steps: 0),
        locations: await tempLocations(),
        overrides: [
          audioBackendProvider.overrideWithValue(FakeAudioBackend()),
          if (reveal) revealAllProvider.overrideWithValue(true),
        ],
      );
      c.listen(stepProvider, (_, _) {});
      await store().debugSetGrowth(GrowthStage.adult, 'genki');
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      await store().markAchievementsSeen();
      await store().rename(longName);
      await before?.call();
      await store().reload();
    });
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          builder: (c, w) => MediaQuery(
            data: MediaQuery.of(
              c,
            ).copyWith(textScaler: TextScaler.linear(text)),
            child: w!,
          ),
          home: home,
        ),
      ),
    );
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
    await t.runAsync(() => closeDbContainer(c));
  }

  /// [text] を含む文字が、どれも最後まで出ている（「…」で切れていない）
  void expectWhole(WidgetTester t, String text) {
    final found = find.textContaining(text, findRichText: true);
    expect(found, findsWidgets, reason: text);
    for (final r in t.renderObjectList(found).whereType<RenderParagraph>()) {
      expect(r.didExceedMaxLines, isFalse, reason: '切れている：$text');
      expect(r.textSize.height, lessThanOrEqualTo(r.size.height + 0.5));
    }
  }

  Finder scrollIn(Key key) => find
      .descendant(of: find.byKey(key), matching: find.byType(Scrollable))
      .first;

  for (final (size, text) in [
    (const Size(390, 844), 1.0),
    (const Size(320, 568), 1.3),
    (const Size(320, 568), 2.0),
    (const Size(375, 667), 3.1),
  ]) {
    final label = '${size.width.toInt()}×${size.height.toInt()}・文字 $text 倍';

    testWidgets('図鑑「素材・どうぐ」：名前が切れず、最後まで送れる（$label）', (t) async {
      await open(
        t,
        home: const ZukanScreen(),
        size: size,
        text: text,
        reveal: true,
      );
      await t.tap(find.byKey(const Key('zukan-tab-items')));
      await settle(t, 10);
      final list = scrollIn(const PageStorageKey('zukan-items'));
      for (final (id, name) in [
        for (final m in IslandCatalog.materials) (m.id, m.name),
        for (final i in SpecialItems.all) ('special-${i.id}', i.name),
      ]) {
        final cell = find.byKey(Key('zukan-$id'));
        await t.scrollUntilVisible(cell, 100, scrollable: list);
        expectWhole(t, name);
      }
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('図鑑「思い出」：たからもの・きねんひんの名前が切れない（$label）', (t) async {
      await open(
        t,
        home: const ZukanScreen(),
        size: size,
        text: text,
        before: () async {
          await store().db.rawDatabase.delete('collectibles');
          for (final i in Collection.all) {
            await store().db.rawDatabase.insert('collectibles', {
              'item_id': i.key,
              'kind': i.kind.name,
              'source': 'find',
              'first_date': '2026-12-20',
              'form': i.form,
              'seen': 1,
            });
          }
        },
      );
      await t.tap(find.byKey(const Key('zukan-tab-memories')));
      await settle(t, 10);
      final list = scrollIn(const Key('zukan-memories'));
      for (final i in Collection.all) {
        await t.scrollUntilVisible(
          find.byKey(Key('memory-${i.id}')),
          100,
          scrollable: list,
        );
        expectWhole(t, i.lines);
      }
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('ホーム：10 文字の名前が切れない。丸いボタンの絵とバッジが重なりすぎない（$label）', (t) async {
      await open(
        t,
        home: GameHomeShell(
          adsReady: false,
          onWatchRewarded: () async {},
          onShowSouvenirs: () async {},
          onRequestPermission: () async {},
        ),
        size: size,
        text: text,
        before: () async {
          for (var i = 0; i < 12; i++) {
            await store().debugAddFood('kinomi');
          }
        },
      );
      expectWhole(t, longName);
      // 丸いボタンの絵（26）。目標の行にも、小さい 🍙 が出る
      final emoji = find.byWidgetPredicate(
        (w) => w is Text && w.data == '🍙' && w.style?.fontSize == 26,
      );
      final circle = t.getRect(
        find.ancestor(of: emoji, matching: find.byType(Container)).first,
      );
      final art = t.getRect(emoji);
      expect(circle.size, const Size(54, 54));
      expect(circle.contains(art.topLeft), isTrue);
      expect(circle.contains(art.bottomRight), isTrue);
      final foods = c.read(inventoryProvider).fold(0, (n, i) => n + i.count);
      final badge = t.getRect(
        find
            .descendant(
              of: find.ancestor(of: emoji, matching: find.byType(Stack)).first,
              matching: find.text('$foods'),
            )
            .first,
      );
      // 絵のまんなかは、いつも見えている
      expect(badge.contains(art.center), isFalse);
      expect(badge.bottom, lessThan(art.center.dy));
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('もちもの：あげる子の名前が切れない（$label）', (t) async {
      await open(t, home: const InventoryScreen(), size: size, text: text);
      expectWhole(t, longName);
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('広告についての説明：最後まで送れて、OK が押せる（$label）', (t) async {
      await t.binding.setSurfaceSize(size);
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        MaterialApp(
          builder: (c, w) => MediaQuery(
            data: MediaQuery.of(
              c,
            ).copyWith(textScaler: TextScaler.linear(text)),
            child: w!,
          ),
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () => AdsBootstrapService.showAttExplanationDialog(c),
              child: const Text('ひらく'),
            ),
          ),
        ),
      );
      await t.tap(find.text('ひらく'));
      await t.pumpAndSettle();
      final body = find.textContaining('アプリは問題なくご利用いただけます。');
      final scroll = find.ancestor(
        of: body,
        matching: find.byType(SingleChildScrollView),
      );
      expect(scroll, findsOneWidget);
      await t.drag(scroll, const Offset(0, -3000));
      await t.pumpAndSettle();
      expect(
        t.getRect(body).bottom,
        lessThanOrEqualTo(t.getRect(scroll).bottom + 1),
      );
      expect(t.takeException(), isNull);
      await t.tap(find.text('OK').hitTestable());
      await t.pumpAndSettle();
      expect(body, findsNothing);
    });
  }
}
