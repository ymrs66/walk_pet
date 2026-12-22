// Ver.2.1：思い出の品の画面（報告書 180）。
// 図鑑のヒント・くわしい画面、発見の演出、前からの人へのまとめ、広告・お知らせとの順番、ステータス。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/services/ad_policy.dart';
import 'package:walk_pet/domain/collection/collection.dart';
import 'package:walk_pet/domain/help/help_topics.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/domain/services/interstitial_controller.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/ad_providers.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/collection_reveal.dart';
import 'package:walk_pet/presentation/screens/game/collection_view.dart';
import 'package:walk_pet/presentation/screens/game/dream_dialog.dart';
import 'package:walk_pet/presentation/screens/game/evolution_overlay.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/screens/game/notice_gate.dart';
import 'package:walk_pet/presentation/screens/game/profile_screen.dart';
import 'package:walk_pet/presentation/screens/game/zukan_screen.dart';
import 'package:walk_pet/presentation/screens/inventory_screen.dart';
import 'package:walk_pet/presentation/screens/island/island_events_screen.dart';
import 'package:walk_pet/presentation/widgets/fit_tab.dart';
import 'package:walk_pet/presentation/widgets/pet2/pet_sprite.dart';
import 'package:walk_pet/presentation/widgets/pet_display.dart';

import '../db/db_test_support.dart';
import '../phase4/audio_service_test.dart' show FakeAudioBackend;
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  late ProviderContainer c;
  late StorageLocations loc;
  late FakeHealthRepository health;
  late FakeClock clock;
  DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
  PetGrowth partner() => store().snapshot.pets.firstWhere((p) => p.isPartner);

  Future<void> settle(WidgetTester t, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> addItem(
    CollectItem i, {
    String source = 'find',
    bool seen = false,
    String? date = '2026-12-20',
  }) => store().db.rawDatabase.insert('collectibles', {
    'item_id': i.key,
    'kind': i.kind.name,
    'source': source,
    'first_date': date,
    'pet_name': 'ぴよすけ',
    'form': i.form,
    'area_id': i.form == null ? null : 'meadow',
    'seen': seen ? 1 : 0,
  });

  Future<void> open(
    WidgetTester t, {
    Future<void> Function()? before,
    bool still = false,
    double text = 1,
    Size size = const Size(390, 844),
    Widget? home,
    List<Override> overrides = const [],
  }) async {
    mockAdsPlatformChannel();
    collectionShowing.value = false;
    clock = FakeClock(DateTime(2026, 12, 21, 10))..install();
    addTearDown(clock.uninstall);
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.runAsync(() async {
      health = FakeHealthRepository(steps: 0);
      loc = await tempLocations();
      final prefs = await preparePrefs({
        'onboarding_completed': true,
        'intro_shown': true,
        'hints_seen': ['partner', 'egg_care'],
      });
      c = await createDbContainer(
        prefs: prefs,
        health: health,
        locations: loc,
        overrides: [
          audioBackendProvider.overrideWithValue(FakeAudioBackend()),
          ...overrides,
        ],
      );
      c.listen(stepProvider, (_, _) {});
      await store().debugSetGrowth(GrowthStage.adult, 'genki');
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      await store().markAchievementsSeen();
      await before?.call();
      await store().reload();
    });
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          builder: (c, w) => MediaQuery(
            data: MediaQuery.of(c).copyWith(
              disableAnimations: still,
              textScaler: TextScaler.linear(text),
            ),
            child: w!,
          ),
          home:
              home ??
              GameHomeShell(
                adsReady: false,
                onWatchRewarded: () async {},
                onShowSouvenirs: () async {},
                onRequestPermission: () async {},
              ),
        ),
      ),
    );
    await settle(t, 6);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
    await t.runAsync(() => closeDbContainer(c));
  }

  testWidgets('もちもので おさんぽ相棒が変身：ホームと同じ案内と、いまの絵（旧版の絵を出さない）', (t) async {
    await open(
      t,
      home: const InventoryScreen(),
      before: () => store().debugAddFood('mystery_berry'),
    );
    await t.tap(find.text('使ってみる'));
    await settle(t, 12);
    final dialog = find.byKey(const Key('dream-dialog'));
    expect(dialog, findsOneWidget);
    expect(partner().form, isNot('normal'));
    final art = t.widget<PetSprite>(
      find.descendant(of: dialog, matching: find.byType(PetSprite)),
    );
    expect(art.form, partner().form);
    expect(find.byType(PetDisplay), findsNothing);
    expect(find.byKey(const Key('dream-help')), findsOneWidget);
    await close(t);
  });

  testWidgets('もちもののごはんで育ったとき：旧版の「成長しました！」は出さない（ホームの演出で知らせる）', (t) async {
    await open(
      t,
      home: const InventoryScreen(),
      before: () async {
        await store().debugSetGrowth(GrowthStage.baby, null);
        final p = store().snapshot.pets.firstWhere((p) => p.isPartner);
        final child = GrowthConfig.of(p.speciesId).child;
        await store().debugAddEnergy(child - p.energy - 10);
        await store().debugAddFood('osakana');
      },
    );
    expect(partner().stage, GrowthStage.baby);
    await t.tap(find.textContaining('に\nあげる'));
    await settle(t, 12);
    expect(partner().stage, GrowthStage.child, reason: 'ごはんで育った');
    expect(find.text('🎉 成長しました！'), findsNothing);
    expect(find.byType(PetDisplay), findsNothing);
    expect(NoticeGate.celebrationWaiting(store().snapshot.pets), isTrue);
    await close(t);
  });

  final reveal = find.byKey(const Key('treasure-reveal'));
  final past = find.byKey(const Key('past-keepsakes'));
  final flower = Collection.treasure('moon_flower')!;
  final leaf = Collection.treasure('golden_leaf')!;
  bool waiting() => collectionWaiting(store().snapshot.collection);

  test('届いた画像があるときは、15 枚ともアプリの一覧と同じ名前', () {
    final files = Directory(Collection.dir)
        .listSync()
        .map((f) => f.uri.pathSegments.last)
        .where((n) => n.endsWith('.webp'))
        .toSet();
    // 正式画像は Git に入れない。ない環境では絵文字で動く
    if (files.isEmpty) return;
    expect(files, {for (final i in Collection.all) i.asset.split('/').last});
  });

  group('ホーム', () {
    for (final still in [false, true]) {
      testWidgets('受け取ったのに見ていないたからもの：ホームで 1 つずつ・1 回だけ（動きを減らす：$still）', (
        t,
      ) async {
        await open(
          t,
          still: still,
          before: () async {
            await addItem(flower);
            await addItem(leaf);
          },
        );
        await settle(t);
        expect(reveal, findsOneWidget);
        expect(collectionShowing.value, isTrue);
        for (var i = 0; i < 2; i++) {
          await settle(t, still ? 6 : 50);
          expect(
            [
              flower,
              leaf,
            ].where((x) => find.text(x.name).evaluate().isNotEmpty),
            hasLength(1),
          );
          await t.tap(reveal);
          await settle(t, 14);
        }
        expect(reveal, findsNothing);
        expect(collectionShowing.value, isFalse);
        expect(waiting(), isFalse);
        expect(t.takeException(), isNull);
        await close(t);
      });
    }

    testWidgets('前からの達成分：1 枚にまとめる。変身中の子がいれば、ゆめのちからも伝える', (t) async {
      await open(
        t,
        before: () async {
          for (final k in Collection.keepsakes) {
            await store().db.rawDatabase.delete(
              'collectibles',
              where: 'item_id = ?',
              whereArgs: [k.key],
            );
            await addItem(k, source: 'retro', date: null);
          }
          await store().debugSetForm(PetForm.fairy);
        },
      );
      await settle(t);
      expect(past, findsOneWidget);
      expect(find.text('はじめての\nたまごのから'), findsOneWidget);
      expect(find.textContaining('「ゆめのちから」が 宿ったよ'), findsOneWidget);
      await t.tap(find.byKey(const Key('past-keepsakes-close')));
      await settle(t, 14);
      expect(past, findsNothing);
      expect(waiting(), isFalse);
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('途中でアプリを閉じたら、まだ見せていない物だけが残る', (t) async {
      await open(
        t,
        still: true,
        before: () async {
          await addItem(flower);
          await addItem(leaf);
        },
      );
      await settle(t);
      await t.tap(reveal);
      await settle(t, 10);
      expect(reveal, findsOneWidget, reason: '2 つめが出ている');
      expect(store().snapshot.collection.where((r) => r.waiting), hasLength(1));
      await close(t);
      collectionShowing.value = false;
    });

    testWidgets('進化の演出が先。終わるまで、思い出の品は出さない', (t) async {
      await open(
        t,
        still: true,
        before: () async {
          await addItem(flower);
          await store().db.rawDatabase.update(
            'pets',
            {'stage_seen': 'child'},
            where: 'id = ?',
            whereArgs: [partner().id],
          );
        },
      );
      expect(partner().evolutionPending, isTrue);
      await settle(t, 10);
      expect(evolutionShowing.value, isTrue);
      expect(reveal, findsNothing);
      for (var i = 0; i < 30 && evolutionShowing.value; i++) {
        await t.tapAt(const Offset(195, 420));
        await t.pump(const Duration(seconds: 1));
        await settle(t, 2);
      }
      expect(evolutionShowing.value, isFalse);
      await settle(t, 20);
      expect(reveal, findsOneWidget, reason: '進化のあとに出る');
      await t.tap(reveal);
      await settle(t, 14);
      await close(t);
    });

    testWidgets('広告：思い出の品が待っている・出ている間は「画面がふさがっている」と伝える', (t) async {
      late _Ads ads;
      await open(
        t,
        still: true,
        overrides: [
          interstitialControllerProvider.overrideWith(
            (ref) => ads = _Ads(
              store: ref.watch(gameStoreProvider),
              tracker: ref.watch(adUsageTrackerProvider),
              gate: FullScreenAdGate(),
              shower: null,
            ),
          ),
        ],
      );
      Future<void> feedInBag({bool treasure = false}) async {
        await t.tap(find.text('もちもの').last);
        await settle(t, 3);
        await t.runAsync(() async {
          await store().debugAddFood('kinomi');
          clock.advance(const Duration(hours: 3));
          final r = await store().offerFood('kinomi', petId: partner().id);
          expect(r.ok, isTrue);
          if (treasure) await addItem(flower);
          await store().reload();
        });
        await settle(t, 2);
        await t.tap(find.text('ホーム').last);
        await t.pump();
      }

      c.read(interstitialControllerProvider);
      await feedInBag();
      expect(ads.busy, [false]);
      await settle(t);
      await feedInBag(treasure: true);
      expect(ads.busy, [false, true]);
      await settle(t);
      expect(reveal, findsOneWidget);
      expect(ads.canStill!(), isFalse, reason: '読み込みの間に演出が始まったら出さない');
      await t.tap(reveal);
      await settle(t, 14);
      expect(collectionShowing.value, isFalse);
      await close(t);
    });
  });

  testWidgets('お知らせカードは、思い出の品の演出のあと', (t) async {
    IslandBalance.debugBaseFind = 0;
    addTearDown(() => IslandBalance.debugBaseFind = null);
    await open(
      t,
      still: true,
      before: () async {
        await store().debugSetForm(PetForm.fairy);
        health.setSuccess(10000);
        await c.read(gameActionsProvider).sync(SyncReason.launch);
        expect(store().snapshot.islandFinds.any((f) => f.claimable), isTrue);
        await store().markAchievementsSeen();
        // 妖精が見つける物とは別の物（同じだと「また出会った」になる）
        await addItem(Collection.treasure('old_key')!);
      },
    );
    await settle(t);
    expect(reveal, findsOneWidget);
    expect(findNoticeShowing.value, isFalse);
    await t.tap(reveal);
    await settle(t, 40);
    expect(reveal, findsNothing);
    expect(findNoticeShowing.value, isTrue);
    expect(find.textContaining('たからものを 見つけたよ！'), findsWidgets);
    await close(t);
  });

  testWidgets('島のできごと：はじめての物は「？？？」→ 受け取ると演出 → 名前が出る', (t) async {
    IslandBalance.debugBaseFind = 0;
    addTearDown(() => IslandBalance.debugBaseFind = null);
    await open(
      t,
      still: true,
      home: const IslandEventsScreen(),
      before: () async {
        await store().debugSetForm(PetForm.fairy);
        health.setSuccess(10000);
        await c.read(gameActionsProvider).sync(SyncReason.launch);
      },
    );
    expect(find.textContaining('たからもの　？？？'), findsOneWidget);
    await t.tap(find.byKey(const Key('island-claim')));
    await settle(t, 14);
    expect(reveal, findsOneWidget);
    expect(islandRewardShowing.value, isTrue);
    await t.tap(reveal);
    await settle(t, 14);
    final got = store().snapshot.collection.singleWhere(
      (r) => r.item.form != null,
    );
    expect(got.waiting, isFalse);
    expect(find.textContaining('たからもの　？？？'), findsNothing);
    expect(find.textContaining('たからもの　${got.item.name}'), findsOneWidget);
    expect(islandRewardShowing.value, isFalse);
    expect(t.takeException(), isNull);
    await close(t);
  });

  for (final (size, text) in [
    (const Size(390, 844), 1.0),
    (const Size(320, 568), 2.0),
  ]) {
    final label = '${size.width.toInt()}×${size.height.toInt()}・文字 $text 倍';

    testWidgets('図鑑：未入手は影とヒントだけ・持っている物は記録（$label）', (t) async {
      await open(
        t,
        size: size,
        text: text,
        home: const ZukanScreen(),
        before: () => addItem(flower, seen: true),
      );
      // タブの名前は、いちばん大きい文字でも切れない（枠の中に収まる）
      for (final name in ['いきもの', '素材・どうぐ', '思い出']) {
        final tab = find.widgetWithText(FitTab, name);
        final box = t.getRect(tab);
        final word = t.getRect(
          find.descendant(of: tab, matching: find.text(name)),
        );
        expect(word.left, greaterThanOrEqualTo(box.left - 0.5), reason: name);
        expect(word.right, lessThanOrEqualTo(box.right + 0.5), reason: name);
      }
      await t.tap(find.byKey(const Key('zukan-tab-memories')));
      await settle(t, 10);
      expect(find.text('たからもの  1 / 9'), findsOneWidget);
      // 題名には数を出さない（種族の数が、思い出の数に見えるため）。種族の数は「いきもの」の見出しだけ
      expect(find.text('図鑑'), findsOneWidget);
      expect(find.byKey(const Key('zukan-pets-count')), findsNothing);
      // 変身の記録がなくても、その姿のたからものを持っていれば「？？？」にしない
      final fairy = DreamForm.all.firstWhere((f) => f.id == flower.form);
      expect(find.text('${fairy.emoji} ${fairy.name}'), findsOneWidget);
      await t.tap(find.byKey(const Key('dream-help')));
      await settle(t, 6);
      expect(find.text(HelpTopics.dream.lead), findsOneWidget);
      expect(find.textContaining('「おさんぽ相棒」のときだけ'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text('わかった'));
      await settle(t, 8);
      final list = find
          .descendant(
            of: find.byKey(const Key('zukan-memories')),
            matching: find.byType(Scrollable),
          )
          .first;
      Future<void> tapItem(CollectItem i) async {
        final cell = find.byKey(Key('memory-${i.id}'));
        await t.scrollUntilVisible(cell, 120, scrollable: list);
        await t.ensureVisible(cell);
        await settle(t, 3);
        await t.tap(cell);
        await settle(t, 6);
      }

      await tapItem(flower);
      expect(find.text(flower.description), findsOneWidget);
      expect(find.text('2026年12月20日'), findsOneWidget);
      expect(find.textContaining('ぴよすけ（'), findsOneWidget);
      expect(find.text('はじまりの草原'), findsOneWidget);
      expect(find.byKey(const Key('memory-hint')), findsNothing);
      await t.tap(find.text('とじる'));
      await settle(t, 8);

      for (final i in [
        Collection.treasure('old_key')!,
        Collection.keepsakes.last,
      ]) {
        await tapItem(i);
        expect(find.byKey(const Key('memory-hint')), findsOneWidget);
        expect(find.text(i.name), findsNothing);
        expect(find.text(i.description), findsNothing);
        await t.tap(find.text('とじる'));
        await settle(t, 8);
      }
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('もちもの：いちばん下の食材まで送れる（$label）', (t) async {
      await open(
        t,
        size: size,
        text: text,
        home: const InventoryScreen(),
        before: () async {
          for (final f in ['kinomi', 'ninjin', 'osakana', 'mystery_berry']) {
            await store().debugAddFood(f);
          }
        },
      );
      expect(t.takeException(), isNull);
      final list = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      await t.scrollUntilVisible(find.text('？の木の実'), 150, scrollable: list);
      expect(find.text('？の木の実').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('変身の案内：言葉と「ゆめのちからって？」。はみ出さない（$label）', (t) async {
      await open(
        t,
        size: size,
        text: text,
        home: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => showDreamDialog(context, partner()),
            child: const Text('ひらく'),
          ),
        ),
      );
      await t.runAsync(() => store().debugSetForm(PetForm.fairy));
      await t.tap(find.text('ひらく'));
      await settle(t, 8);
      expect(find.text('ゆめのすがたに\nなったよ！'), findsOneWidget);
      expect(find.textContaining('変身しました'), findsNothing);
      expect(find.textContaining('」に なったよ！'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('dream-help')));
      await settle(t, 3);
      await t.tap(find.byKey(const Key('dream-help')));
      await settle(t, 6);
      expect(find.text(HelpTopics.dream.lead), findsOneWidget);
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('演出・まとめが、はみ出さない（$label）', (t) async {
      await open(
        t,
        still: true,
        size: size,
        text: text,
        before: () async {
          for (final k in Collection.keepsakes) {
            await store().db.rawDatabase.delete(
              'collectibles',
              where: 'item_id = ?',
              whereArgs: [k.key],
            );
            await addItem(k, source: 'retro');
          }
          await addItem(flower);
        },
      );
      await settle(t);
      expect(past, findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.byKey(const Key('past-keepsakes-close')));
      await settle(t, 14);
      expect(reveal, findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(reveal);
      await settle(t, 14);
      expect(reveal, findsNothing);
      await close(t);
    });
  }

  testWidgets('ステータス：変身中だけ、残りの時間と回数。使い切ったとき・相棒でないとき', (t) async {
    await open(
      t,
      home: Consumer(
        builder: (_, ref, _) =>
            ProfileScreen(speciesId: partner().speciesId, petId: partner().id),
      ),
    );
    final line = find.byKey(const Key('status-dream'));
    expect(line, findsNothing);
    await t.runAsync(() => store().debugSetForm(PetForm.fairy));
    await settle(t);
    expect(find.textContaining('ゆめのちから：あと 15回'), findsOneWidget);
    expect(find.textContaining('ゆめのすがた：あと '), findsOneWidget);
    await t.runAsync(() async {
      await store().db.rawDatabase.update('pets', {'dream_left': 0});
      await store().reload();
    });
    await settle(t);
    expect(find.textContaining('つかいきったよ'), findsOneWidget);
    expect(line, findsOneWidget);
    expect(find.byKey(const Key('dream-help')), findsOneWidget);
    await close(t);
  });

  test('記録の行：分からないことは書かない・前の端末の思い出', () {
    List<String> labels(CollectRecord r) => [
      for (final (a, b) in memoryRows(r)) '$a=$b',
    ];
    expect(
      labels(
        CollectRecord(item: flower, source: 'transfer', count: 3, seen: true),
      ),
      ['いつの 思い出？=前の端末からの 思い出', '出会った回数=3回'],
    );
    expect(
      labels(
        CollectRecord(
          item: Collection.keepsakes.first,
          source: 'retro',
          count: 1,
          seen: true,
        ),
      ),
      isEmpty,
    );
  });
}

class _Ads extends InterstitialController {
  _Ads({
    required super.store,
    required super.tracker,
    required super.gate,
    required super.shower,
  });
  final busy = <bool>[];
  bool Function()? canStill;

  @override
  Future<void> recordAction() async {}

  @override
  Future<AdBlock?> maybeShow({
    required String placement,
    bool screenBusy = false,
    bool Function()? canStillShow,
  }) async {
    busy.add(screenBusy);
    canStill = canStillShow;
    return AdBlock.disabled;
  }
}
