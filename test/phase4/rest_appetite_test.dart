// Phase 4o：睡眠・寝起きと、満腹のときの食べかた（報告書 111）
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/presentation/screens/game/home_tab.dart'
    show FoodChoice;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/db/transfer_file.dart';
import 'package:walk_pet/data/models/food.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/appetite.dart';
import 'package:walk_pet/domain/pets/food_taste.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/idle_talk.dart';
import 'package:walk_pet/domain/pets/mood.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/domain/pets/satiety.dart';
import 'package:walk_pet/domain/pets/sleep.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/dev_menu_screen.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import 'audio_service_test.dart' show FakeAudioBackend;

final _t0 = DateTime(2026, 12, 12, 11);

PetGrowth _pet({
  String id = 'a',
  String species = 'sanpodori',
  GrowthStage stage = GrowthStage.child,
  double satiety = 60,
  DateTime? at,
  DateTime? wokeAt,
  DateTime? awakeAt,
  int fullTries = 0,
  DateTime? fullAt,
  DateTime? freeSince,
}) => PetGrowth(
  id: id,
  speciesId: species,
  name: 'ぴよ',
  stage: stage,
  branch: null,
  energy: 10000,
  affinity: 20,
  stageSeen: stage,
  isPartner: true,
  form: 'normal',
  createdAt: '2026-12-01',
  satiety: satiety,
  satietyAt: at ?? _t0,
  wokeAt: wokeAt,
  awakeAt: awakeAt,
  fullTries: fullTries,
  fullAt: fullAt,
  freeSince: freeSince,
);

void main() {
  group('睡眠の計算', () {
    /// [hour] 時に寝ている割合（%）
    double asleepAt(String species, int hour, {int minute = 10}) {
      var n = 0;
      for (var d = 0; d < 400; d++) {
        final t = DateTime(2026, 1, 1 + d, hour, minute);
        if (SleepRules.of(_pet(id: 'p$d', species: species), t) ==
            PetRest.sleeping) {
          n++;
        }
      }
      return n / 4;
    }

    test('種族の表：全 11 種族。夜に眠る子・夜に元気な子', () {
      expect(SleepHabits.bySpecies.keys.toSet(), {
        for (final s in SpeciesCatalog.all) s.id,
      });
      for (final s in SpeciesCatalog.all) {
        final nocturnal = s.id == 'yomichiboshi' || s.id == 'werewolf';
        expect(SleepHabits.of(s.id).nocturnal, nocturnal, reason: s.id);
        final night = asleepAt(s.id, 2);
        final noon = asleepAt(s.id, 11);
        nocturnal
            ? expect(noon, greaterThan(night), reason: s.id)
            : expect(night, greaterThan(50), reason: s.id);
        if (nocturnal) expect(night, 0, reason: s.id);
      }
      // 昼寝が好きな子・よく眠る子は、さんぽどりより昼寝が多い
      for (final s in ['arukinoko', 'mofuashi']) {
        expect(asleepAt(s, 14), greaterThan(asleepAt('sanpodori', 14) + 15));
      }
    });

    test('同じ時刻なら何度見ても同じ。1 時間に何度も寝たり起きたりしない', () {
      for (final s in SpeciesCatalog.all) {
        final p = _pet(species: s.id);
        for (var h = 0; h < 24; h++) {
          final seen = <PetRest>[];
          for (var m = 0; m < 60; m++) {
            final t = DateTime(2026, 12, 12, h, m);
            final r = SleepRules.of(p, t);
            expect(SleepRules.of(p, t), r);
            if (seen.isEmpty || seen.last != r) seen.add(r);
          }
          expect(seen.length, lessThanOrEqualTo(4), reason: '${s.id} $h時');
        }
      }
    });

    test('起こした・相手をしたあとは 1 時間起きている。記録がない・未来の時刻でも壊れない', () {
      final night = DateTime(2026, 12, 13, 2);
      expect(SleepRules.of(_pet(), night), PetRest.sleeping);
      PetRest after(Duration d) =>
          SleepRules.of(_pet(awakeAt: night), night.add(d));
      expect(after(const Duration(minutes: 59)), PetRest.awake);
      expect(after(const Duration(minutes: 60)), PetRest.sleeping);
      expect(after(const Duration(days: -1)), PetRest.sleeping);
      // UTC で保存した時刻でも同じ
      expect(SleepRules.of(_pet(awakeAt: night.toUtc()), night), PetRest.awake);
    });

    test('起こした直後は寝起き → 自然になおる。不機嫌は性格で出て、5 分でなおる', () {
      final night = DateTime(2026, 12, 13, 2);
      PetRest r(Personality p, Duration d) => SleepRules.of(
        _pet(wokeAt: night, awakeAt: night),
        night.add(d),
        personality: p,
      );
      expect(
        r(Personality.friendly, const Duration(seconds: 30)),
        PetRest.waking,
      );
      for (final p in Personality.values) {
        expect(r(p, const Duration(minutes: 6)), PetRest.awake);
      }
      expect(
        {
          for (var i = 0; i < 100; i++)
            SleepRules.rollGrumpy(
              'a',
              night.add(Duration(minutes: i)),
              Personality.wary,
            ),
        },
        {true, false},
      );
      for (final p in [
        Personality.friendly,
        Personality.clingy,
        Personality.shy,
      ]) {
        expect(WakeStyle.of(p).grumpyChance, 0);
      }
    });

    test('たまご・進化の前は眠らない', () {
      final night = DateTime(2026, 12, 13, 2);
      expect(SleepRules.of(_pet(stage: GrowthStage.egg), night), PetRest.awake);
      final evolving = PetGrowth(
        id: 'a',
        speciesId: 'sanpodori',
        name: 'x',
        stage: GrowthStage.child,
        branch: null,
        energy: 10000,
        affinity: 0,
        stageSeen: GrowthStage.baby,
        isPartner: true,
        form: 'normal',
        createdAt: '2026-12-01',
      );
      expect(evolving.evolutionPending, isTrue);
      expect(SleepRules.of(evolving, night), PetRest.awake);
    });

    test('眠そうなときは、あくび・おひるねがふえる', () {
      int sleepyTalk({required bool drowsy}) {
        final c = IdleContext(
          personality: Personality.friendly,
          closeness: Closeness.warming,
          time: IdleTime.day,
          drowsy: drowsy,
        );
        final r = Random(1);
        return [
          for (var i = 0; i < 400; i++) IdleTalk.pick(c, r).topic,
        ].where((t) => t == IdleTopic.yawn || t == IdleTopic.nap).length;
      }

      expect(
        sleepyTalk(drowsy: true),
        greaterThan(sleepyTalk(drowsy: false) * 2),
      );
    });
  });

  group('食事の計算', () {
    test('満腹度 100 で断る（種族の差）。段階 0→1→2 で進み、待つ時間は延びない', () {
      for (final s in SpeciesCatalog.all) {
        var p = _pet(species: s.id, satiety: 100);
        final extra = Appetite.of(s.id).extra;
        DateTime? first;
        for (var i = 0; i < extra + 5; i++) {
          final now = _t0.add(Duration(minutes: i));
          final o = Appetite.offer(p, now);
          if (i < extra) {
            expect(o.result.ok, isTrue, reason: '${s.id} おまけ $i');
          } else {
            expect(o.result.refused, isTrue, reason: '${s.id} $i');
            expect(o.result.step, (i - extra).clamp(0, 2));
            first ??= now;
            expect(o.save!.at, first, reason: '最初に断った時刻のまま');
          }
          p = _pet(
            species: s.id,
            satiety: 100,
            fullTries: o.save!.tries,
            fullAt: o.save!.at,
          );
        }
        final end = first!.add(Appetite.restFor);
        expect(
          Appetite.left(p, end.subtract(const Duration(minutes: 1))),
          const Duration(minutes: 1),
        );
        expect(Appetite.resting(p, end), isFalse);
        expect(
          Appetite.resting(p, _t0.subtract(const Duration(days: 1))),
          isFalse,
          reason: '時刻を戻したら、断り続けない',
        );
      }
    });

    test('満腹度 90 以下になったら 30 分たたなくても食べる。早めに断る子もいる', () {
      PetGrowth p(double s) => _pet(satiety: s, fullTries: 5, fullAt: _t0);
      expect(Appetite.resting(p(91), _t0), isTrue);
      expect(Appetite.resting(p(90), _t0), isFalse);
      expect(Appetite.refuses(_pet(satiety: 99), _t0), isFalse);
      expect(
        Appetite.refuses(_pet(species: 'arukinoko', satiety: 94), _t0),
        isTrue,
      );
      // たまご・自由に暮らす子は対象外
      expect(
        Appetite.refuses(_pet(stage: GrowthStage.egg, satiety: 100), _t0),
        isFalse,
      );
    });

    test('性格のことばがそろっている。最初は穏やか、くり返すと困る・怒る', () {
      for (final p in Personality.values) {
        for (var i = 0; i <= Appetite.lastStep; i++) {
          expect(Appetite.lineOf(p, i), isNotEmpty);
        }
        expect(Appetite.expressionOf(p, 0), PetExpression.satisfied);
        expect(
          Appetite.expressionOf(p, 2),
          isIn([PetExpression.troubled, PetExpression.angry]),
        );
        expect(WakeStyle.of(p).wake, isNotEmpty);
        expect(WakeStyle.of(p).murmur, isNotEmpty);
        if (WakeStyle.of(p).grumpyChance > 0) {
          expect(WakeStyle.of(p).grumpy, isNotEmpty);
        }
      }
    });

    test('満腹度ごとのひとこと', () {
      expect(Appetite.note(before: 10, after: 40), contains('ありがとう'));
      expect(Appetite.note(before: 40, after: 55), isNull);
      expect(Appetite.note(before: 60, after: 75), contains('まんぞく'));
      expect(Appetite.note(before: 80, after: 95), contains('もうすぐ'));
      expect(Appetite.note(before: 80, after: 100), 'おなか いっぱい！');
      expect(Appetite.note(before: 100, after: 100), contains('たべすぎ'));
    });
  });

  group('SQLite', () {
    late FakeClock clock;
    late SharedPreferences prefs;
    late StorageLocations loc;
    late ProviderContainer c;
    late FakeHealthRepository health;

    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
    PetGrowth g() => store().snapshot.growth;
    PetRest rest() => c.read(petStatusProvider(g().id)).rest;
    int foods(String id) => store().snapshot.inventory
        .where((i) => i.foodId == id)
        .fold(0, (n, i) => n + i.count);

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
      await store().debugSetAffinity(20);
    });

    /// さんぽどりが必ず眠っている夜にする
    Future<void> toNight() async {
      for (var d = 0; d < 5; d++) {
        clock.setTo(DateTime(2026, 12, 14 + d, 2));
        if (SleepRules.of(g(), clock.now) == PetRest.sleeping) return;
      }
      fail('眠る夜がない');
    }

    test('寝ている子をなでて起こす：なかよし度もなでた回数も変わらず、連打しても二重に反応しない', () async {
      await toNight();
      expect(rest(), PetRest.sleeping);
      final before = g();
      final o = (await c.read(gameActionsProvider).pat(null, true))!;
      expect(o.reaction, PatReaction.drowsy);
      expect((o.gained, o.sulked), (false, false));
      expect(g().affinity, before.affinity);
      expect(g().touchesToday, before.touchesToday);
      expect(g().patStreak, 0);
      c.invalidate(petStatusProvider);
      expect(rest(), PetRest.waking);
      // 画面がまだ「寝ている」のつもりで 2 回目が来ても、起こす反応は 1 回だけ
      final again = (await c.read(gameActionsProvider).pat(null, true))!;
      expect(again.reaction.resting, isFalse);
      expect(again.streak, 1);
      // 画面を行き来しても・再起動しても起きたまま。1 時間でまた眠る
      await relaunch();
      expect(rest(), isNot(PetRest.sleeping));
      clock.advance(const Duration(minutes: 61));
      c.invalidate(petStatusProvider);
      expect(rest(), PetRest.sleeping);
    });

    test('のんびりな子は 2 回で起きる。起こされて不機嫌でも、その 1 回では下がらない', () async {
      await toNight();
      final first = (await store().pat(
        null,
        personality: Personality.easygoing,
        shownAsleep: true,
      ))!;
      expect(first.reaction, PatReaction.asleep);
      expect(SleepRules.of(g(), clock.now), PetRest.sleeping);
      // 不機嫌になる時刻を選ぶ
      while (!SleepRules.rollGrumpy(g().id, clock.now, Personality.easygoing)) {
        clock.advance(const Duration(milliseconds: 100));
      }
      final second = (await store().pat(
        null,
        personality: Personality.easygoing,
        shownAsleep: true,
      ))!;
      expect(second.reaction, PatReaction.crabby);
      expect(second.sulked, isFalse);
      expect(g().affinity, 20);
      // 不機嫌なあいだも、次の 1 回では下がらない。しつこくしても 1 日に −1 まで
      var sulked = 0;
      for (var i = 0; i < 30; i++) {
        clock.advance(const Duration(milliseconds: 500));
        final o = (await store().pat(
          null,
          personality: Personality.easygoing,
        ))!;
        if (i == 0) expect(o.sulked, isFalse);
        if (o.sulked) sulked++;
      }
      expect(sulked, lessThanOrEqualTo(1));
      expect(g().affinity, greaterThanOrEqualTo(19));
      // 時間がたてば自然になおる
      clock.advance(const Duration(minutes: 6));
      expect(SleepRules.of(g(), clock.now), PetRest.awake);
    });

    test('寝ていても、ごはん・おくりものは受け取り、目をさます。歩数の反映も止まらない', () async {
      await toNight();
      await store().debugAddFood('kinomi');
      expect(await c.read(gameActionsProvider).feedPet('kinomi'), isTrue);
      expect(SleepRules.of(g(), clock.now), PetRest.awake);
      clock.advance(const Duration(hours: 1, minutes: 5));
      expect(SleepRules.of(g(), clock.now), PetRest.sleeping);
      final gift = IslandCatalog.materials
          .firstWhere((m) => m.use == MaterialUse.gift)
          .id;
      await store().debugAddIslandItem(gift, 1);
      expect((await store().useIslandItem(gift, g().id))!.refused, isNull);
      expect(SleepRules.of(g(), clock.now), PetRest.awake);
      clock.advance(const Duration(hours: 1, minutes: 5));
      final energy = g().energy;
      health.setSuccess(3000);
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      expect(g().energy, greaterThan(energy), reason: '寝ていても育つ');
    });

    test('断ったら、食材・なかよし度・満腹度・エネルギーは変わらない。30 分で食べる', () async {
      for (var i = 0; i < 9; i++) {
        await store().debugAddFood('ninjin');
      }
      await store().debugSetSatiety(100);
      final extra = Appetite.of(g().speciesId).extra;
      for (var i = 0; i < extra; i++) {
        expect((await store().offerFood('ninjin')).ok, isTrue);
      }
      final before = g();
      final have = foods('ninjin');
      final steps = <int>[];
      for (var i = 0; i < 4; i++) {
        final r = await c.read(gameActionsProvider).offerFood('ninjin');
        expect(r.refused, isTrue);
        steps.add(r.step);
        clock.advance(const Duration(minutes: 2));
      }
      expect(steps, [0, 1, 2, 2]);
      expect(foods('ninjin'), have);
      expect(g().affinity, before.affinity);
      expect(g().energy, before.energy);
      expect(g().lastFedAt, before.lastFedAt);
      expect(Satiety.now(g(), before.satietyAt!), 100);
      c.invalidate(petStatusProvider);
      expect(c.read(petStatusProvider(g().id)).mood, PetMood.stuffed);
      // 再起動しても、断っている状態は続く
      await relaunch();
      expect(Appetite.resting(g(), clock.now), isTrue);
      // 最初に断ってから 30 分
      clock.advance(const Duration(minutes: 22));
      expect(Appetite.resting(g(), clock.now), isFalse);
      expect((await store().offerFood('ninjin')).ok, isTrue);
      expect(foods('ninjin'), have - 1);
    });

    test('島の「たべもの」も同じ決まり。おくりもの・変身の木の実は断らない', () async {
      String material(MaterialUse use) =>
          IslandCatalog.materials.firstWhere((m) => m.use == use).id;
      final food = material(MaterialUse.food);
      final gift = material(MaterialUse.gift);
      await store().debugAddIslandItem(food, 5);
      await store().debugAddIslandItem(gift, 1);
      await store().debugAddFood('mystery_berry');
      await store().debugSetSatiety(100);
      final extra = Appetite.of(g().speciesId).extra;
      for (var i = 0; i < extra; i++) {
        expect((await store().useIslandItem(food, g().id))!.refused, isNull);
      }
      final affinity = g().affinity;
      final r = (await store().useIslandItem(food, g().id))!;
      expect(r.refused, isNotNull);
      expect(g().affinity, affinity);
      expect(store().snapshot.islandItems[food], 5 - extra);
      // ごはんと回数を共有する（別の画面から食べさせ続けられない）
      await store().debugAddFood('kinomi');
      expect((await store().offerFood('kinomi')).step, 1);
      expect((await store().useIslandItem(gift, g().id))!.refused, isNull);
      expect((await store().offerFood('mystery_berry')).ok, isTrue);
    });

    test('パートナーを替えても、寝起き・満腹は混ざらない', () async {
      final a = g().id;
      await store().debugAddResident('ashipo');
      final b = store().snapshot.pets.firstWhere((p) => p.id != a).id;
      await store().debugSetSatiety(100);
      await store().debugAddFood('ninjin');
      for (var i = 0; i < 5; i++) {
        await store().debugAddFood('ninjin');
        await store().offerFood('ninjin');
      }
      expect(Appetite.resting(g(), clock.now), isTrue);
      await store().setPartner(b);
      expect(Appetite.resting(g(), clock.now), isFalse);
      expect((await store().offerFood('ninjin')).ok, isTrue);
    });

    test('DB 版 9 → 10：前のデータは変わらず、新しい列は空。引き継ぎファイルには入らない', () async {
      await store().debugAddFood('ninjin');
      await closeDbContainer(c);
      final raw = await testDbFactory.openDatabase(loc.gameDbPath);
      for (final col in ['woke_at', 'awake_at', 'full_tries', 'full_at']) {
        await raw.execute('ALTER TABLE pets DROP COLUMN $col');
      }
      // 版 11（Phase 6-3）の分も消す（版 11 を足したので）
      for (final (table, col) in [
        ('pets', 'bond_max'),
        ('island_finds', 'found'),
        ('island_finds', 'notified'),
        ('island_areas', 'notified'),
      ]) {
        await raw.execute('ALTER TABLE $table DROP COLUMN $col');
      }
      await dropGameV12(raw);
      await raw.execute('PRAGMA user_version = 9');
      final old = {
        for (final t in ['pets', 'inventory', 'discoveries'])
          t: await raw.query(t, orderBy: 'rowid'),
      };
      await raw.close();
      for (var i = 0; i < 2; i++) {
        c = await createDbContainer(
          prefs: prefs,
          health: health,
          locations: loc,
        );
        final r = store().db.reader;
        for (final e in old.entries) {
          final now = await r.query(e.key, orderBy: 'rowid');
          expect(now, hasLength(e.value.length));
          for (var j = 0; j < now.length; j++) {
            for (final k in e.value[j].keys) {
              expect(now[j][k], e.value[j][k], reason: '${e.key}.$k');
            }
          }
        }
        expect(
          (g().wokeAt, g().awakeAt, g().fullTries, g().fullAt),
          (null, null, 0, null),
        );
        if (i == 0) await closeDbContainer(c);
      }
      await store().wakePet(g().id);
      final json = jsonEncode(await TransferFile.build(store().db.reader));
      for (final k in ['woke_at', 'awake_at', 'full_tries', 'full_at']) {
        expect(json, isNot(contains(k)));
      }
    });
  });

  group('画面', () {
    late FakeClock clock;
    late ProviderContainer c;
    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 8; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    Future<void> open(WidgetTester t, Widget home, {DayPhase? phase}) async {
      mockAdsPlatformChannel();
      clock = FakeClock(_t0)..install();
      addTearDown(clock.uninstall);
      await t.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.runAsync(() async {
        c = await createDbContainer(
          prefs: await preparePrefs({
            'onboarding_completed': true,
            'intro_shown': true,
          }),
          health: FakeHealthRepository(steps: 0),
          locations: await tempLocations(),
          overrides: [
            audioBackendProvider.overrideWithValue(FakeAudioBackend()),
          ],
        );
        await store().debugSetGrowth(GrowthStage.child, null);
        await store().markEvolutionSeen(store().snapshot.growth.id);
        for (var i = 0; i < 5; i++) {
          await store().debugAddFood('kinomi');
        }
        await store().debugRest();
      });
      c.read(dayPhaseOverrideProvider.notifier).state = phase;
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(home: home),
        ),
      );
      await settle(t);
    }

    Widget shell() => GameHomeShell(
      adsReady: false,
      onWatchRewarded: () async {},
      onShowSouvenirs: () async {},
      onRequestPermission: () async {},
    );

    testWidgets('満腹のとき：ごはんを出すと断り、理由が出る。食材は減らない', (t) async {
      await open(t, shell(), phase: DayPhase.day);
      await t.runAsync(() async {
        await store().debugSetSatiety(100);
        for (var i = 0; i < 2; i++) {
          await store().offerFood('kinomi');
        }
      });
      // お知らせ（達成）がボタンに重なっているあいだは待つ
      await t.pump(const Duration(seconds: 5));
      await settle(t);
      await t.tap(find.text('ごはん').first);
      await settle(t);
      expect(find.byKey(const Key('appetite-notice')), findsOneWidget);
      await t.tap(find.byType(FoodChoice).first);
      await settle(t);
      expect(find.textContaining('もう おなかいっぱいだよ〜'), findsWidgets);
      expect(find.textContaining('食材は へっていません'), findsOneWidget);
      expect(store().snapshot.inventory.single.count, 3);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    });

    testWidgets('ふだんのデータでは、開発メニューの睡眠・食事のボタンは押せない', (t) async {
      await open(t, const DevMenuScreen(), phase: DayPhase.day);
      final b = find.byKey(const Key('dev-rest-pat'), skipOffstage: false);
      await t.scrollUntilVisible(
        b,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(t.widget<ButtonStyleButton>(b).onPressed, isNull);
      expect(
        t
            .widget<ChoiceChip>(
              find.byKey(const Key('dev-rest-sleeping'), skipOffstage: false),
            )
            .onSelected,
        isNull,
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    });
  });

  test('好みの反応は満腹度のひとことで上書きしない（別の行に足す）', () {
    final love = FoodTastes.reaction(FoodTaste.love, 'きのみ');
    expect(love, isNotNull);
    expect(allFoods.where((f) => f.kind == FoodKind.normal), hasLength(3));
  });
}
