// Ver.2.1：たまごのお世話（報告書 174、ご確認ずみの数値）。
// - なでる：そだち +50・なかよし度 +1（1 日 3 回）。あたためる：+200・+1（1 日 1 回）
// - お世話の分は、ごはんの 1 日 500 と合わせて数える。かえった日も、0 からにならない
// - 続けて 8 回目からは なかよし度 −1（1 日 1 回・0 未満にしない）。成長は減らない
// - 1,000 で 1 回だけ かえる。連打しても、二重に入らない
// - 日付を戻しても増えない。放っておいても、減る物がない
// - 歩数の台帳・連続記録・島の探索・おみやげは変わらない。たまごは ごはんを食べない
// - DB 版 12・13 → 14：前のデータは変わらない
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/db_schema.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/db/transfer_file.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/help/help_topics.dart';
import 'package:walk_pet/domain/home/home_events.dart';
import 'package:walk_pet/domain/pets/appetite.dart';
import 'package:walk_pet/domain/pets/egg_care.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/hint_provider.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/screens/game/profile_screen.dart';
import 'package:walk_pet/presentation/screens/inventory_screen.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import '../phase4/audio_service_test.dart' show FakeAudioBackend;

final _t0 = DateTime(2026, 12, 21, 12);

void main() {
  late FakeClock clock;
  late SharedPreferences prefs;
  late StorageLocations loc;
  late ProviderContainer c;
  late FakeHealthRepository health;

  DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
  GameActions actions() => c.read(gameActionsProvider);
  PetGrowth pet(String id) =>
      store().snapshot.pets.firstWhere((p) => p.id == id);
  String partner() => store().snapshot.growth.id;

  Future<void> launch([Map<String, Object> values = const {}]) async {
    clock = FakeClock(_t0)..install();
    addTearDown(clock.uninstall);
    prefs = await preparePrefs(values);
    loc = await tempLocations();
    health = FakeHealthRepository(steps: 0);
    c = await createDbContainer(
      prefs: prefs,
      health: health,
      locations: loc,
      overrides: [audioBackendProvider.overrideWithValue(FakeAudioBackend())],
    );
  }

  Future<void> relaunch() async {
    await closeDbContainer(c);
    c = await createDbContainer(prefs: prefs, health: health, locations: loc);
  }

  Future<void> setRow(String id, Map<String, Object?> v) async {
    await store().db.rawDatabase.update(
      'pets',
      v,
      where: 'id = ?',
      whereArgs: [id],
    );
    await store().debugCalmPet(null); // 画面へ知らせる
  }

  /// 相棒ではないたまごを足す
  Future<String> addEgg({int energy = 0, String species = 'ashipo'}) async {
    await store().debugAddResident(species);
    final id =
        (await store().db.rawDatabase.query(
              'pets',
              where: 'is_partner = 0',
              orderBy: 'rowid DESC',
              limit: 1,
            )).first['id']
            as String;
    await setRow(id, {
      'growth_stage': 'egg',
      'stage_seen': 'egg',
      'branch': null,
      'energy': energy,
      'affinity': 0,
      'satiety_at': null,
      'free_since': null,
    });
    return id;
  }

  group('決まり（純粋な関数）', () {
    PatOutcome at(
      int streak, {
      int touches = 3,
      bool sulked = false,
      int a = 5,
    }) => PatRules.react(
      personality: Personality.wary,
      affinity: a,
      streak: streak,
      touchesToday: touches,
      sulkedToday: sulked,
      egg: true,
    );

    test('数値（ご確認ずみ）', () {
      expect(EggCare.patGrowth, 50);
      expect(EggCare.patLimit, 3);
      expect(EggCare.warmGrowth, 200);
      expect(EggCare.warmAffinity, 1);
      expect(
        EggCare.patGrowth * EggCare.patLimit + EggCare.warmGrowth,
        350,
        reason: '1 日のお世話は 350 まで（孵化 1,000 に 3 日）',
      );
    });

    test('4 回目：減らない・注意だけ → 5〜7：そっと → 8：−1', () {
      expect(at(3, touches: 2).gained, isTrue);
      expect(at(4).line, PatLines.eggEnough);
      for (final n in [5, 6, 7]) {
        expect(at(n).line, PatLines.eggRest);
        expect(at(n).sulked, isFalse, reason: '$n 回目では減らさない');
      }
      expect(at(8).line, PatLines.eggTired);
      expect(at(8).sulked, isTrue);
      expect(at(8, sulked: true).sulked, isFalse, reason: '1 日 1 回');
      expect(at(8, a: 0).sulked, isFalse, reason: '0 未満にしない');
      expect(at(20, touches: 1).sulked, isFalse, reason: '上限の前は減らさない');
    });

    test('入る量は、ごはんと合わせて 500 まで', () {
      expect(EggCare.amount(200, 0), 200);
      expect(EggCare.amount(200, 400), 100);
      expect(EggCare.amount(200, 500), 0);
      expect(EggCare.amount(200, 900), 0);
    });

    test('きょう済みか：翌日で戻る。日付を戻しても「済み」', () {
      expect(EggCare.doneToday(null, '2026-12-21'), isFalse);
      expect(EggCare.doneToday('2026-12-21', '2026-12-21'), isTrue);
      expect(EggCare.doneToday('2026-12-21', '2026-12-22'), isFalse);
      expect(EggCare.doneToday('2026-12-21', '2026-12-20'), isTrue);
    });
  });

  group('SQLite', () {
    setUp(launch);

    test('なでる 3 回と あたためる 1 回で 350・なかよし度 +4。それ以上は増えない', () async {
      final id = partner();
      expect(pet(id).stage, GrowthStage.egg);
      final got = [
        for (var i = 0; i < 4; i++) (await actions().pat(id, false))!.growth,
      ];
      expect(got, [50, 50, 50, 0]);
      expect(pet(id).warmedToday, isFalse);
      final w = await actions().warmEgg(id);
      expect((w.status, w.growth), (WarmStatus.warmed, 200));
      expect(pet(id).warmedToday, isTrue);
      final again = await actions().warmEgg(id);
      expect((again.status, again.growth), (WarmStatus.already, 0));
      expect(pet(id).energy, 350);
      expect(pet(id).affinity, 4);
      expect(pet(id).foodGrowthToday, 350);
    });

    test('ペットごとに数える。相棒を替えても・開きなおしても、回数は戻らない', () async {
      final a = partner();
      final b = await addEgg();
      await actions().pat(a, false);
      await actions().warmEgg(a);
      expect((await actions().warmEgg(b)).growth, 200, reason: '相棒でなくてもよい');
      expect((pet(a).energy, pet(b).energy), (250, 200));
      await store().setPartner(b);
      await relaunch();
      expect(pet(b).isPartner, isTrue);
      expect((await actions().warmEgg(a)).status, WarmStatus.already);
      expect((await actions().warmEgg(b)).status, WarmStatus.already);
      expect(pet(a).touchesToday, 1);
      expect((pet(a).energy, pet(b).energy), (250, 200));
    });

    test('続けてなでる：7 回目まで減らない・8 回目で −1・同じ日に 2 回は減らない。成長は減らない', () async {
      final id = partner();
      for (var i = 0; i < 7; i++) {
        await actions().pat(id, false);
      }
      expect(pet(id).affinity, 3);
      final o = (await actions().pat(id, false))!;
      expect(o.sulked, isTrue);
      expect(pet(id).affinity, 2);
      for (var i = 0; i < 6; i++) {
        expect((await actions().pat(id, false))!.sulked, isFalse);
      }
      expect(pet(id).affinity, 2);
      expect(pet(id).energy, 150);
    });

    test('間をあければ、続けて数えない（8 回なでても減らない）', () async {
      final id = partner();
      for (var i = 0; i < 10; i++) {
        await actions().pat(id, false);
        clock.advance(const Duration(minutes: 2));
      }
      expect(pet(id).affinity, 3);
    });

    test('1,000 ちょうどで 1 回だけ かえる。演出は まだ（今までの孵化が出る）', () async {
      final id = await addEgg(energy: 799);
      final w = await actions().warmEgg(id);
      expect(w.evolved, isFalse);
      expect((pet(id).energy, pet(id).stage), (999, GrowthStage.egg));
      final o = (await actions().pat(id, false))!;
      expect(o.evolved, isTrue);
      expect(pet(id).stage, GrowthStage.baby);
      expect(pet(id).stageSeen, GrowthStage.egg);
      expect(
        store().snapshot.discoveries,
        contains('ashipo/baby/base'),
        reason: '図鑑にも入る',
      );
      expect((await actions().warmEgg(id)).status, WarmStatus.unavailable);
    });

    test('連打：同時に呼んでも、二重に入らない', () async {
      final id = partner();
      final w = await Future.wait([
        for (var i = 0; i < 5; i++) actions().warmEgg(id),
      ]);
      expect(w.where((r) => r.status == WarmStatus.warmed), hasLength(1));
      await Future.wait([for (var i = 0; i < 6; i++) actions().pat(id, false)]);
      expect(pet(id).energy, 350);
    });

    test('かえった日：ごはんの残りは 500 − お世話の分。困った顔で始まらない', () async {
      final id = await addEgg(energy: 700);
      for (var i = 0; i < 7; i++) {
        await actions().pat(id, false);
      }
      expect((await actions().warmEgg(id)).evolved, isTrue);
      final p = pet(id);
      expect((p.energy, p.foodGrowthToday), (1050, 350));
      expect(p.patStreak, 0);
      expect(p.touchesToday, 3, reason: 'なでた回数は引き継ぐ');
      await store().debugSetSatiety(20, petId: id);
      await store().debugAddFood('osakana'); // あしぽ：だいすき 360
      final r = await actions().offerFood('osakana', petId: id);
      expect((r.ok, r.growth), (true, 150));
      expect(pet(id).foodGrowthToday, 500);
    });

    test('翌日に戻る。日付を戻しても増えない', () async {
      final id = partner();
      Future<int> care() async {
        final e = pet(id).energy;
        for (var i = 0; i < 4; i++) {
          await actions().pat(id, false);
        }
        await actions().warmEgg(id);
        return pet(id).energy - e;
      }

      expect(await care(), 350);
      clock.advance(const Duration(days: 1));
      await relaunch();
      expect(pet(id).warmedToday, isFalse);
      expect(await care(), 350);
      for (final d in [-1, -3, 4]) {
        clock.advance(Duration(days: d));
        await relaunch();
        expect(await care(), 0, reason: '日付を $d 日');
      }
    });

    test('放っておいても、何も減らない', () async {
      final id = partner();
      await actions().pat(id, false);
      await actions().warmEgg(id);
      final (e, a) = (pet(id).energy, pet(id).affinity);
      clock.advance(const Duration(days: 40));
      await relaunch();
      expect((pet(id).energy, pet(id).affinity), (e, a));
      expect(pet(id).stage, GrowthStage.egg);
    });

    test('歩数の台帳・連続記録・島の探索・おみやげ・広告の記録は変わらない', () async {
      final db = store().db.rawDatabase;
      const h = DbSchema.healthAlias;
      Future<List<Object>> all() async => [
        for (final q in [
          'SELECT * FROM $h.energy_grants',
          'SELECT * FROM $h.step_days',
          'SELECT island_points, max_seen_date FROM meta',
          'SELECT * FROM streak',
          'SELECT * FROM grants',
          'SELECT * FROM inventory',
        ])
          await db.rawQuery(q),
      ];
      final keys = prefs.getKeys().toSet();
      final before = await all();
      for (var i = 0; i < 9; i++) {
        await actions().pat(partner(), false);
      }
      await actions().warmEgg(partner());
      expect(await all(), before);
      expect(prefs.getKeys(), keys, reason: '広告の回数なども書かない');
    });

    test('たまごは ごはん（？の木の実も）を食べない。食材は減らない', () async {
      final b = await addEgg();
      for (final food in ['osakana', 'mystery_berry']) {
        await store().debugAddFood(food);
        for (final id in [null, partner(), b]) {
          final r = await actions().offerFood(food, petId: id);
          expect(r.status, FeedStatus.unavailable);
        }
      }
      expect(store().snapshot.inventory.map((i) => i.count), [1, 1]);
      expect((pet(b).form, pet(b).energy), ('normal', 0));
    });

    test('途中で落ちたら、すべて元のまま', () async {
      final id = partner();
      GameDatabase.debugCrashAt = 'warmEgg:beforeCommit';
      await expectLater(actions().warmEgg(id), throwsA(isA<SimulatedCrash>()));
      GameDatabase.debugCrashAt = null;
      await relaunch();
      expect((pet(id).energy, pet(id).affinity), (0, 0));
      expect(pet(id).warmedToday, isFalse);
      expect((await actions().warmEgg(id)).growth, 200);
    });

    for (final from in [12, 13]) {
      test('DB 版 $from → いまの版：前のデータは変わらず、そのままお世話できる', () async {
        final egg = await addEgg(energy: 640);
        await setRow(partner(), {'energy': 777, 'affinity': 9});
        final db = store().db.rawDatabase;
        const added = {
          'warm_date', 'food_growth_date', 'food_growth_today', //
          'collection_from',
        };
        Future<Map<String, List<Map<String, Object?>>>> dump() async {
          final d = store().db.rawDatabase;
          return {
            for (final t in await d.rawQuery(
              "SELECT name FROM main.sqlite_master WHERE type = 'table' "
              // 思い出の品（版 15）は collection_test で確かめる
              "AND name NOT LIKE 'sqlite_%' AND name != 'collectibles'",
            ))
              t['name']! as String: [
                for (final r in await d.query(t['name']! as String))
                  {
                    for (final e in r.entries)
                      if (!added.contains(e.key) && e.key != 'revision')
                        e.key: e.value,
                  },
              ],
          };
        }

        final before = await dump();
        from == 12 ? await dropGameV13(db) : await dropGameV14(db);
        await db.execute('PRAGMA main.user_version = $from');
        await relaunch();
        final v = await store().db.rawDatabase.rawQuery(
          'PRAGMA main.user_version',
        );
        expect(v.first.values.first, DbSchema.gameVersion);
        expect(await dump(), before);
        expect(pet(egg).warmedToday, isFalse);
        expect((await actions().warmEgg(egg)).growth, 200);
        expect(pet(egg).energy, 840);
      });
    }

    test('引き継ぎファイルには、あたためた日を書かない', () async {
      await actions().warmEgg(partner());
      final d = (await store().db.read(TransferFile.build)).value!;
      for (final p in (d['pets'] as List).cast<Map>()) {
        expect(p.keys, isNot(contains('warm_date')));
      }
    });

    test('もうすぐ うまれそう：相棒ではない 800 以上のたまごだけ', () async {
      final a = await addEgg(energy: 799);
      expect(HomeEvents.hatchSoon(store().snapshot.pets), isEmpty);
      await setRow(a, {'energy': 800});
      await setRow(partner(), {'energy': 900});
      final e = HomeEvents.hatchSoon(store().snapshot.pets).single;
      expect((e.petId, e.key), (a, 'hatch:$a'));
      expect(
        HomeEvents.all(store().snapshot.pets).map((e) => e.key),
        contains('hatch:$a'),
      );
    });
  });

  group('画面', () {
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
      Future<void> Function()? before,
      bool still = false,
      bool hinted = true,
      double text = 1,
      Size size = const Size(390, 844),
      Widget? home,
    }) async {
      mockAdsPlatformChannel();
      await t.binding.setSurfaceSize(size);
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.runAsync(() async {
        await launch({
          'onboarding_completed': true,
          'intro_shown': true,
          'hints_seen': ['partner', if (hinted) 'egg_care'],
        });
        await before?.call();
        await store().markAchievementsSeen();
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
      await settle(t, 4);
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
      await t.runAsync(() => closeDbContainer(c));
    }

    final warm = find.byKey(const Key('egg-warm'));

    for (final still in [false, true]) {
      testWidgets('あたためる：そだち +200 → 「あたため済み」（動きを減らす：$still）', (t) async {
        await open(t, still: still);
        expect(find.text('ごはん'), findsNothing);
        expect(
          find.descendant(of: warm, matching: find.text('あたためる')),
          findsOneWidget,
        );
        await t.tap(warm);
        await settle(t);
        expect(find.text('そだち +200'), findsOneWidget);
        expect(pet(partner()).energy, 200);
        expect(find.text('あたため済み'), findsOneWidget);
        await t.pump(const Duration(seconds: 5));
        await t.tap(warm);
        await settle(t);
        expect(find.text('もう 十分 あたたかいみたい'), findsOneWidget);
        expect(pet(partner()).energy, 200);
        await close(t);
      });
    }

    testWidgets('生まれた子は、いままでどおり「ごはん」', (t) async {
      await open(
        t,
        before: () => store().debugSetGrowth(GrowthStage.baby, null),
      );
      expect(warm, findsNothing);
      expect(find.text('ごはん'), findsOneWidget);
      await close(t);
    });

    testWidgets('はじめての説明は 1 回だけ', (t) async {
      await open(t, hinted: false);
      expect(find.textContaining(HelpTopics.egg.hint!), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.runAsync(
        () => c.read(hintsProvider.notifier).markSeen(HelpTopics.egg.id),
      );
      await settle(t, 2);
      expect(find.textContaining(HelpTopics.egg.hint!), findsNothing);
      await close(t);
    });

    for (final (w, h, x) in [(320.0, 568.0, 1.0), (320.0, 568.0, 2.0)]) {
      testWidgets('狭い画面（$w×$h・文字 $x 倍）でも、はみ出さない', (t) async {
        await open(t, hinted: false, size: Size(w, h), text: x);
        expect(t.takeException(), isNull);
        await t.ensureVisible(warm);
        await t.pump();
        await t.tap(warm);
        await settle(t);
        expect(pet(partner()).energy, 200);
        expect(t.takeException(), isNull);
        await close(t);
      });
    }

    for (final (w, h, x) in [(390.0, 844.0, 1.0), (320.0, 568.0, 2.0)]) {
      testWidgets('ステータス：きょうの残り回数（$w×$h・文字 $x 倍）', (t) async {
        await open(
          t,
          size: Size(w, h),
          text: x,
          home: Consumer(
            builder: (context, ref, _) => ProfileScreen(
              speciesId: ref.watch(petsProvider).first.speciesId,
              petId: ref.watch(petsProvider).first.id,
            ),
          ),
        );
        String left() =>
            t.widget<Text>(find.byKey(const Key('status-egg-care'))).data!;
        expect(left(), 'なでる：あと 3回（1日3回まで）\nあたためる：あと 1回（1日1回）');
        Future<void> act(Future<void> Function() f) async {
          await t.runAsync(f);
          await settle(t, 2);
        }

        final id = partner();
        await act(() => actions().pat(id));
        expect(left(), startsWith('なでる：あと 2回'));
        await act(() async {
          for (var i = 0; i < 4; i++) {
            await actions().pat(id);
          }
          await actions().warmEgg(id);
        });
        expect(left(), 'なでる：きょうは おしまい（1日3回まで）\nあたためる：きょうは おしまい（1日1回）');
        // 日付を戻しても、残りは増えて見えない。翌日には戻る
        clock.setTo(_t0.subtract(const Duration(days: 1)));
        await act(() => store().debugCalmPet(null));
        expect(left(), startsWith('なでる：きょうは おしまい'));
        clock.setTo(_t0.add(const Duration(days: 1)));
        await act(() => store().debugCalmPet(null));
        expect(left(), 'なでる：あと 3回（1日3回まで）\nあたためる：あと 1回（1日1回）');
        // 生まれたあとは出さない
        await act(() => setRow(id, {'growth_stage': 'baby'}));
        expect(find.byKey(const Key('status-egg-care')), findsNothing);
        expect(t.takeException(), isNull);
        await close(t);
      });
    }

    testWidgets('ほかのたまごが もうすぐ：帯を押すと、その子を見せる（相棒は替えない）', (t) async {
      late String egg;
      late String me;
      await open(
        t,
        before: () async {
          await store().debugSetGrowth(GrowthStage.adult, 'genki');
          await store().markEvolutionSeen(partner());
          me = partner();
          egg = await addEgg(energy: 900);
          await setRow(egg, {'nickname': 'てくた'});
        },
      );
      final band = find.text('てくたが もうすぐ うまれそう');
      expect(band, findsOneWidget);
      await t.tap(band);
      await settle(t, 6);
      expect(c.read(homePetProvider).id, egg);
      expect(partner(), me);
      expect(band, findsNothing, reason: '見ている間は出さない');
      expect(warm, findsOneWidget);
      await close(t);
    });

    testWidgets('もちもの：たまごにはあげられず、お世話の仕方を案内する', (t) async {
      await open(
        t,
        before: () => store().debugAddFood('osakana'),
        home: const InventoryScreen(),
      );
      expect(find.byKey(const Key('feed-target-egg')), findsOneWidget);
      expect(find.byKey(const Key('food-growth-osakana')), findsNothing);
      final give = t.widget<ElevatedButton>(
        find.ancestor(
          of: find.textContaining('に\nあげる'),
          matching: find.byType(ElevatedButton),
        ),
      );
      expect(give.onPressed, isNull);
      await close(t);
    });
  });
}
