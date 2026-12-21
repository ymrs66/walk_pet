// Phase 4m：満腹度・機嫌・ステータス画面（報告書 101）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/domain/pets/food_growth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/models/pet_emotion.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/mood.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/domain/pets/satiety.dart';
import 'package:walk_pet/domain/pets/sleep.dart';
import 'package:walk_pet/domain/services/ads_bootstrap_service.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/screens/game/profile_screen.dart';
import 'package:walk_pet/presentation/widgets/ads/anchored_banner_ad.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';
import 'package:walk_pet/data/models/food.dart';
import 'package:walk_pet/presentation/widgets/pet2/pet_status.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

final _t0 = DateTime(2026, 12, 12, 12);

PetGrowth _pet({
  double? satiety = 80,
  int hoursAgo = 0,
  String species = 'sanpodori',
  GrowthStage stage = GrowthStage.child,
  int affinity = 0,
  int touches = 0,
  bool partner = true,
  DateTime? fed,
  int patStreak = 0,
  DateTime? patAt,
  String id = 'a',
}) => PetGrowth(
  id: id,
  speciesId: species,
  name: 'ＷＷＷＷＷＷＷＷＷＷ',
  stage: stage,
  branch: null,
  energy: 10000,
  affinity: affinity,
  stageSeen: stage,
  isPartner: partner,
  form: 'normal',
  createdAt: '2026-12-01',
  touchesToday: touches,
  lastFedAt: fed,
  satiety: satiety,
  satietyAt: _t0.subtract(Duration(hours: hoursAgo)),
  patStreak: patStreak,
  patAt: patAt?.toIso8601String(),
);

void main() {
  group('計算（純粋な関数）', () {
    test('1 時間に 3 減る。0〜100 を出ない。時刻が戻っても増減しない', () {
      int at(double v, Duration d) => Satiety.exact(v, _t0, _t0.add(d)).round();
      expect(at(80, Duration.zero), 80);
      expect(at(80, const Duration(hours: 1)), 77);
      expect(at(80, const Duration(hours: 24)), 8);
      expect(at(80, const Duration(days: 365)), 0);
      expect(at(80, const Duration(days: -30)), 80);
      expect(Satiety.after(90, 50), 100);
      expect(Satiety.after(0, 15), 15);
    });

    test('回復量：きのみ 15・にんじん 30・おさかな 50。だいすき 1.2 倍・にがて 0.8 倍', () {
      expect(Satiety.coversAllFoods, isTrue);
      expect(Satiety.foods['kinomi'], 15);
      expect(Satiety.foods['ninjin'], 30);
      expect(Satiety.foods['osakana'], 50);
      // ころみち：おさかな だいすき・にんじん にがて
      expect(Satiety.foodGain('koromichi', 'osakana'), 60);
      expect(Satiety.foodGain('koromichi', 'ninjin'), 24);
      expect(Satiety.foodGain('koromichi', 'kinomi'), 15);
    });

    test('アップデート：最後の食事がわかれば計算、古すぎれば 50、わからなければ 80', () {
      DateTime ago(int h) => _t0.subtract(Duration(hours: h));
      expect(Satiety.migrated(ago(5), _t0), 85);
      expect(Satiety.migrated(ago(500), _t0), 50);
      expect(Satiety.migrated(null, _t0), 80);
      expect(Satiety.migrated(ago(-5), _t0), 80, reason: '未来の時刻は信頼しない');
    });

    test('住人は 50 より下がらない。たまごは おなかがすかない', () {
      expect(Satiety.now(_pet(hoursAgo: 500), _t0), 0);
      expect(Satiety.now(_pet(hoursAgo: 500, partner: false), _t0), 50);
      expect(Satiety.now(_pet(hoursAgo: 500, stage: GrowthStage.egg), _t0), 80);
    });
  });

  group('機嫌', () {
    PetMood mood(
      PetGrowth p, {
      PetRest rest = PetRest.awake,
      Personality? as,
    }) =>
        MoodRules.of(
          p,
          _t0,
          rest: rest,
          personality: as ?? Personality.easygoing,
        );

    test('満腹度・なかよし度・ふれあい・性格で変わる', () {
      expect(mood(_pet(satiety: 10)), PetMood.hungry);
      expect(mood(_pet(satiety: 30)), PetMood.grumpy);
      expect(mood(_pet(satiety: 50)), PetMood.normal);
      expect(mood(_pet()), PetMood.good);
      expect(mood(_pet(affinity: 40, touches: 1)), PetMood.great);
      expect(mood(_pet(satiety: 50), as: Personality.friendly), PetMood.good);
      expect(mood(_pet(satiety: 50), as: Personality.clingy), PetMood.grumpy);
    });

    test('寝ている・寝起き・眠そうも機嫌に出る。たまごは たまごの中', () {
      PetMood at(PetRest r, {double satiety = 80}) =>
          mood(_pet(satiety: satiety), rest: r);
      expect(at(PetRest.sleeping, satiety: 0), PetMood.asleep);
      expect(at(PetRest.waking), PetMood.waking);
      expect(at(PetRest.grumpy), PetMood.crabby);
      expect(at(PetRest.sleepy), PetMood.sleepy);
      expect(at(PetRest.sleepy, satiety: 0), PetMood.hungry);
      expect(
        mood(_pet(stage: GrowthStage.egg), rest: PetRest.sleeping),
        PetMood.egg,
      );
    });

    test('なですぎた直後は「すねている」。1 分たてば なおる', () {
      PetMood after(int seconds) => mood(
        _pet(patStreak: 50, patAt: _t0.subtract(Duration(seconds: seconds))),
      );
      expect(after(5), PetMood.sulking);
      expect(after(61), isNot(PetMood.sulking));
      // 怒り顔は、すねている間に ときどき（Phase 6-8）
      expect(PetMood.sulking.expression, PetExpression.sulky);
    });
  });

  group('SQLite', () {
    late FakeClock clock;
    late SharedPreferences prefs;
    late StorageLocations loc;
    late ProviderContainer c;
    late FakeHealthRepository health;

    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
    PetGrowth pet(String id) =>
        store().snapshot.pets.firstWhere((p) => p.id == id);
    int now([String? id]) =>
        Satiety.now(id == null ? store().snapshot.growth : pet(id), clock.now);
    Future<void> relaunch() async {
      await closeDbContainer(c);
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    setUp(() async {
      clock = FakeClock(_t0)..install();
      addTearDown(clock.uninstall);
      prefs = await preparePrefs({});
      loc = await tempLocations();
      health = FakeHealthRepository(steps: 0);
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
      await store().debugSetGrowth(GrowthStage.child, null);
    });

    test('はじめは 80。時間で減り、再起動・同期・日付変更を重ねても二重に減らない', () async {
      expect(now(), 80);
      clock.advance(const Duration(hours: 10));
      for (var i = 0; i < 3; i++) {
        await relaunch();
        await c.read(gameActionsProvider).sync(SyncReason.launch);
        await c.read(gameActionsProvider).touchPet();
        expect(now(), 50);
      }
      clock.advance(const Duration(hours: 5)); // 日付が変わる
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      expect(now(), 35);
    });

    test('時刻を戻す・進めるをくり返しても、満腹度は動かない', () async {
      clock.advance(const Duration(hours: 2));
      expect(now(), 74);
      for (var i = 0; i < 3; i++) {
        clock.advance(const Duration(days: -10));
        await c.read(gameActionsProvider).sync(SyncReason.launch);
        expect(now(), 80, reason: '戻っているあいだは、記録した値のまま');
        clock.advance(const Duration(days: 10));
        await c.read(gameActionsProvider).sync(SyncReason.launch);
        expect(now(), 74);
      }
    });

    test('ごはん：食材が 1 つ減り、満腹度となかよし度が上がる。食材がなければ何も変わらない', () async {
      await store().debugSetSatiety(20);
      await store().debugAddFood('ninjin');
      final s = store().snapshot;
      final gain = Satiety.foodGain(s.growth.speciesId, 'ninjin');
      final affinity = s.growth.affinity;
      final energy = s.growth.energy;
      expect(await c.read(gameActionsProvider).feedPet('ninjin'), isTrue);
      expect(now(), 20 + gain);
      expect(store().snapshot.growth.affinity, greaterThan(affinity));
      // Ver.2.1：ごはんでも少し育つ（にんじん 200 に好みの倍率。上限の中）
      expect(
        store().snapshot.growth.energy,
        energy + FoodGrowth.gain(s.growth.speciesId, 'ninjin'),
        reason: '育成エネルギーは、ごはんの分だけ増える',
      );
      expect(store().snapshot.inventory.where((i) => i.foodId == 'ninjin'), []);
      expect(await c.read(gameActionsProvider).feedPet('ninjin'), isFalse);
      expect(now(), 20 + gain);
    });

    test('ごはんの途中で落ちたら、食材も満腹度も元のまま', () async {
      await store().debugSetSatiety(20);
      await store().debugAddFood('ninjin');
      GameDatabase.debugCrashAt = 'feed:pet';
      await expectLater(store().feed('ninjin'), throwsA(isA<SimulatedCrash>()));
      GameDatabase.debugCrashAt = null;
      await relaunch();
      expect(now(), 20);
      expect(store().snapshot.inventory.single.count, 1);
      // ごはんで育った分も、食材と一緒に元のまま（Ver.2.1：二重・片方だけ をなくす）
      expect(store().snapshot.growth.foodGrowthToday, 0);
    });

    test('おなかがすいても、なかよし度・エネルギー・段階は減らない', () async {
      await store().debugSetAffinity(30);
      final before = store().snapshot.growth;
      clock.advance(const Duration(days: 60));
      await relaunch();
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      final after = store().snapshot.growth;
      expect(now(), 0);
      expect(after.affinity, before.affinity);
      expect(after.energy, before.energy);
      expect(after.stage, before.stage);
    });

    test('ペットごとに独立。パートナーを替えても混ざらず、値も飛ばない', () async {
      final a = store().snapshot.growth.id;
      await store().debugAddResident('ashipo');
      final b = store().snapshot.pets.firstWhere((p) => p.id != a).id;
      await store().debugSetSatiety(40);
      expect(now(b), 80);
      clock.advance(const Duration(hours: 30));
      expect(now(a), 0);
      expect(now(b), 50, reason: '住人は島で食べる');
      await c.read(gameActionsProvider).setPartner(b);
      expect(now(b), 50, reason: '替えたとたんに空腹にならない');
      expect(now(a), 50, reason: '住人になったら島で食べる');
      clock.advance(const Duration(hours: 5));
      expect(now(b), 35);
      await store().debugAddFood('osakana');
      await store().feed('osakana');
      expect(now(b), greaterThan(60));
      expect(now(a), 50, reason: 'ほかの子は変わらない');
    });

    test('パートナーを替えたら、機嫌もその子のものになる', () async {
      final a = store().snapshot.growth.id;
      await store().debugAddResident('ashipo');
      final b = store().snapshot.pets.firstWhere((p) => p.id != a).id;
      c.listen(emotionProvider, (_, _) {});
      await store().debugSetSatiety(5);
      await pumpEventQueue();
      expect(c.read(emotionProvider), PetEmotion.hungry);
      await store().setPartner(b);
      await pumpEventQueue();
      expect(c.read(emotionProvider), PetEmotion.normal);
    });

    test('島の「たべもの」は少し回復、「おくりもの」は回復しない。なかよしの実は回復', () async {
      final id = store().snapshot.growth.id;
      String material(MaterialUse use) =>
          IslandCatalog.materials.firstWhere((m) => m.use == use).id;
      final food = material(MaterialUse.food);
      final gift = material(MaterialUse.gift);
      await store().debugSetSatiety(20);
      await store().debugAddIslandItem(food, 1);
      await store().debugAddIslandItem(gift, 1);
      await store().debugAddSpecialItem('friendship_berry', 1);
      expect(await store().useIslandItem(gift, id), isNotNull);
      expect(now(), 20);
      expect(await store().useIslandItem(food, id), isNotNull);
      expect(now(), 30);
      await c.read(gameActionsProvider).useSpecialItem('friendship_berry');
      expect(now(), 40);
    });

    test('たまごは減らない。かえったときから減りはじめる', () async {
      await store().debugSetGrowth(GrowthStage.egg, null);
      clock.advance(const Duration(days: 5));
      expect(now(), 80);
      await store().debugAddEnergy(GrowthConfig.of('sanpodori').baby);
      expect(store().snapshot.growth.stage, GrowthStage.baby);
      expect(now(), 80, reason: 'たまごだった時間は数えない');
      clock.advance(const Duration(hours: 1));
      expect(now(), 77);
    });
  });

  group('画面', () {
    late SharedPreferences prefs;
    setUp(() async {
      mockAdsPlatformChannel();
      prefs = await preparePrefs({
        'onboarding_completed': true,
        'intro_shown': true,
      });
      final clock = FakeClock(_t0)..install();
      addTearDown(clock.uninstall);
    });

    Future<void> pump(
      WidgetTester tester,
      Widget home, {
      required PetGrowth pet,
      Size size = const Size(390, 844),
      double scale = 1,
    }) async {
      final insets = size.width <= 320
          ? const EdgeInsets.only(top: 20)
          : const EdgeInsets.only(top: 24, bottom: 24);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            healthRepositoryProvider.overrideWithValue(
              FakeHealthRepository(steps: 3500),
            ),
            growthProvider.overrideWithValue(pet),
            petsProvider.overrideWithValue([pet]),
            dayPhaseOverrideProvider.overrideWith((ref) => DayPhase.day),
          ],
          child: MaterialApp(
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(c).copyWith(
                textScaler: TextScaler.linear(scale),
                // 実機の上下の余白（320×568 はホームボタンのある機種：上 20・下 0）
                padding: insets,
                viewPadding: insets,
              ),
              child: child!,
            ),
            home: home,
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Widget shell() => GameHomeShell(
      adsReady: true,
      onWatchRewarded: () async {},
      onShowSouvenirs: () async {},
      onRequestPermission: () async {},
    );

    for (final (size, scale) in [
      (const Size(320, 568), 1.0),
      (const Size(360, 640), 1.3),
      (const Size(430, 932), 2.0),
    ]) {
      testWidgets(
        'ホーム ${size.width.toInt()}×${size.height.toInt()} 文字${(scale * 100).toInt()}%：'
        '機嫌・満腹度・ステータスが収まり、ボタンはバナーより上。ペットも見える',
        (tester) async {
          AdsBootstrapService.adsAllowed.value = true;
          addTearDown(() => AdsBootstrapService.adsAllowed.value = false);
          await pump(
            tester,
            shell(),
            pet: _pet(satiety: 10),
            size: size,
            scale: scale,
          );
          expect(tester.takeException(), isNull);
          expect(find.textContaining('🥺'), findsOneWidget);
          final banner = tester.getRect(find.byType(AnchoredBannerAd)).top;
          for (final f in [
            find.byKey(const Key('home-satiety')),
            find.byKey(const Key('home-status')),
            find.text('ごはん').first,
          ]) {
            final r = tester.getRect(f);
            expect(r.bottom, lessThanOrEqualTo(banner));
            expect(r.left, greaterThanOrEqualTo(0));
            expect(r.right, lessThanOrEqualTo(size.width));
          }
          expect(
            tester.getSize(find.byType(LivelyPet)).height,
            greaterThan(64),
            reason: 'ペットが見えて、なでられる大きさ',
          );
        },
      );
    }

    testWidgets('ステータスのボタンで画面が開く（下のタブは増えない）', (tester) async {
      await pump(tester, shell(), pet: _pet(satiety: 64));
      await tester.tap(find.byKey(const Key('home-status')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(ProfileScreen), findsOneWidget);
      expect(find.text('64 / 100'), findsOneWidget);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('ステータス画面：指示の項目がそろう。320 幅・文字 $scale 倍でもはみ出さない', (
        tester,
      ) async {
        await pump(
          tester,
          const ProfileScreen(speciesId: 'sanpodori', petId: 'a'),
          pet: _pet(satiety: 64, affinity: 20),
          size: const Size(320, 4000),
          scale: scale,
        );
        expect(tester.takeException(), isNull);
        for (final k in [
          'profile-name',
          'status-mood',
          'status-satiety',
          'profile-affinity',
          'status-energy',
          'status-boosts',
          'profile-personality',
          'profile-loves',
          'profile-mehs',
          'profile-ability',
          'profile-hint',
        ]) {
          expect(find.byKey(Key(k)), findsOneWidget, reason: k);
        }
      });
    }

    testWidgets('図鑑の種族ページには、個体の状態を出さない', (tester) async {
      await pump(
        tester,
        const ProfileScreen(speciesId: 'sanpodori'),
        pet: _pet(),
      );
      expect(find.byKey(const Key('pet-status')), findsNothing);
    });

    testWidgets('満腹のとき：伝えて、あげるかどうかを選べる。ふつうのときは聞かない', (tester) async {
      final results = <bool>[];
      Widget button(PetGrowth pet, String foodId) => Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => results.add(
              await confirmFeedWhenFull(context, pet, findFoodById(foodId)!),
            ),
            child: const Text('go'),
          ),
        ),
      );
      final full = _pet(satiety: 95);
      await pump(tester, button(full, 'kinomi'), pet: full);
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.textContaining('満腹度は 95'), findsOneWidget);
      await tester.tap(find.byKey(const Key('full-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('full-feed')));
      await tester.pumpAndSettle();
      expect(results, [false, true]);
      await pump(tester, button(_pet(satiety: 50), 'kinomi'), pet: full);
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(results, [false, true, true]);
    });
  });
}
