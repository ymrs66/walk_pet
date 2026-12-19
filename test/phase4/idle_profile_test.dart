// Phase 4g：ペットの自発的なふるまい／Phase 4h：キャラクタープロフィール（報告書 89・90）。
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/idle_talk.dart';
import 'package:walk_pet/domain/pets/mood.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/pet_assets.dart';
import 'package:walk_pet/domain/pets/pet_lines.dart';
import 'package:walk_pet/domain/pets/profile.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/presentation/providers/ad_providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/achievements_view.dart';
import 'package:walk_pet/presentation/screens/game/idle_behavior.dart';
import 'package:walk_pet/presentation/screens/game/profile_screen.dart';
import 'package:walk_pet/presentation/screens/home_screen.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

PetGrowth pet(
  String id,
  String species, {
  String name = 'なまえ',
  GrowthStage stage = GrowthStage.child,
  int affinity = 10,
  bool partner = false,
}) => PetGrowth(
  id: id,
  speciesId: species,
  name: name,
  stage: stage,
  branch: null,
  energy: 30000,
  affinity: affinity,
  stageSeen: stage,
  isPartner: partner,
  form: 'normal',
  createdAt: '',
);

IslandFindRecord rec(
  String petId,
  String petName,
  String material, {
  bool claimed = true,
  String area = 'meadow',
}) => IslandFindRecord(
  date: '2026-12-10',
  slot: 0,
  areaId: area,
  petId: petId,
  petName: petName,
  speciesId: 'sanpodori',
  materialId: material,
  count: 1,
  story: '',
  claimed: claimed,
);

const _ctx = IdleContext(
  personality: Personality.friendly,
  closeness: Closeness.friend,
  time: IdleTime.day,
);

void main() {
  group('Phase 4g：ふるまいの選び方（純粋な関数）', () {
    test('たまごは たまごのセリフだけ・ねているときは ねごとだけ（動かない）', () {
      final r = Random(1);
      const egg = IdleContext(
        personality: Personality.easygoing,
        closeness: Closeness.stranger,
        time: IdleTime.day,
        egg: true,
        residents: [IdleResident(name: 'ぴよすけ')],
      );
      for (var i = 0; i < 30; i++) {
        final b = IdleTalk.pick(egg, r);
        expect(IdleLines.egg, contains(b.line));
      }
      const sleep = IdleContext(
        personality: Personality.friendly,
        closeness: Closeness.friend,
        time: IdleTime.night,
        sleeping: true,
      );
      for (var i = 0; i < 30; i++) {
        final b = IdleTalk.pick(sleep, r);
        expect(b.topic, IdleTopic.sleepTalk);
        expect(b.motion, IdleMotion.none);
      }
    });

    test('データがない話題は出さない（住人・探索・食材・未開の場所）', () {
      final t = IdleTalk.topics(_ctx);
      for (final x in [
        IdleTopic.resident,
        IdleTopic.finds,
        IdleTopic.food,
        IdleTopic.curiosity,
      ]) {
        expect(t, isNot(contains(x)), reason: x.name);
      }
      const full = IdleContext(
        personality: Personality.friendly,
        closeness: Closeness.friend,
        time: IdleTime.day,
        favoriteFood: 'きのみ',
        residents: [IdleResident(name: 'しめじろう')],
        finds: [
          IdleFind(materialName: 'きのこ', areaName: 'きのこの森', finderName: 'しめじろう'),
        ],
        hasUnexplored: true,
      );
      expect(
        IdleTalk.topics(full),
        containsAll([
          IdleTopic.resident,
          IdleTopic.finds,
          IdleTopic.food,
          IdleTopic.curiosity,
        ]),
      );
    });

    test('出会ったばかりはハートを出さない。おひるねは ひる・ゆうがただけ', () {
      const stranger = IdleContext(
        personality: Personality.clingy,
        closeness: Closeness.stranger,
        time: IdleTime.morning,
      );
      expect(IdleTalk.topics(stranger), isNot(contains(IdleTopic.hearts)));
      expect(IdleTalk.topics(stranger), isNot(contains(IdleTopic.nap)));
      expect(IdleTalk.topics(_ctx), contains(IdleTopic.hearts));
      expect(IdleTalk.topics(_ctx), contains(IdleTopic.nap));
    });

    test('どの性格・話題でもセリフがあり、{…} が残らない。いる住人・受け取った素材の名前だけ', () {
      for (final p in Personality.values) {
        for (final c in Closeness.values) {
          final ctx = IdleContext(
            personality: p,
            closeness: c,
            time: IdleTime.evening,
            favoriteFood: 'にんじん',
            residents: const [
              IdleResident(name: 'ぴよすけ'),
              IdleResident(name: 'てくた', egg: true),
            ],
            finds: const [
              IdleFind(
                materialName: 'ふわふわの羽',
                areaName: 'はじまりの草原',
                finderName: 'ぴよすけ',
              ),
            ],
            hasUnexplored: true,
            away: const Duration(hours: 9),
          );
          for (final t in [...IdleTalk.topics(ctx), IdleTopic.greet]) {
            final lines = IdleTalk.lines(ctx, t);
            expect(lines, isNotEmpty, reason: '${p.name}/${t.name}');
            for (final l in lines) {
              expect(l, isNot(contains('{')), reason: l);
              expect(l, isNot(contains('}')), reason: l);
            }
          }
          final res = IdleTalk.lines(ctx, IdleTopic.resident).join();
          expect(res, contains('ぴよすけ'));
          expect(res, contains('てくた、まだ たまごの なか'));
        }
      }
    });

    test('好奇心のセリフは、場所・種族の名前を言わない（ネタバレしない）', () {
      for (final p in Personality.values) {
        final ctx = IdleContext(
          personality: p,
          closeness: Closeness.friend,
          time: IdleTime.day,
          hasUnexplored: true,
        );
        for (final l in IdleTalk.lines(ctx, IdleTopic.curiosity)) {
          for (final a in IslandCatalog.areas) {
            expect(l, isNot(contains(a.name)), reason: l);
          }
          for (final s in SpeciesCatalog.all) {
            expect(l, isNot(contains(s.name)), reason: l);
          }
        }
      }
    });

    test('同じセリフ・同じ話題を続けない', () {
      final r = Random(7);
      final recent = <String>[];
      IdleTopic? last;
      String? prevLine;
      for (var i = 0; i < 300; i++) {
        final b = IdleTalk.pick(_ctx, r, recent: recent, lastTopic: last);
        expect(b.topic, isNot(last));
        expect(b.line, isNot(prevLine));
        recent.add(b.line);
        if (recent.length > IdleRules.memory) recent.removeAt(0);
        last = b.topic;
        prevLine = b.line;
      }
    });

    test('同じセリフは短い間にくり返さない。言えることばがなければ、だまって動く', () {
      for (final m in PetMood.values) {
        final c = IdleContext(
          personality: Personality.friendly,
          closeness: Closeness.friend,
          time: IdleTime.evening,
          mood: m,
          sleeping: m == PetMood.asleep,
          egg: m == PetMood.egg,
        );
        final r = Random(11);
        final said = <String>[], recent = <String>[];
        IdleTopic? last;
        for (var i = 0; i < 400; i++) {
          final b = IdleTalk.pick(c, r, recent: recent, lastTopic: last);
          final before = said.reversed.take(IdleRules.sameAgain);
          if (b.line.isNotEmpty) {
            expect(before, isNot(contains(b.line)), reason: '$m');
          }
          said.add(b.line);
          recent.add(b.line);
          if (recent.length > IdleRules.memory) recent.removeAt(0);
          last = b.topic;
        }
        expect(
          said.where((l) => l.isNotEmpty).length,
          greaterThan(200),
          reason: '$m：だまりこまない',
        );
      }
    });

    test('ことばで責めない・さみしがらせすぎない', () {
      final all = [
        ...IdleLines.longAway,
        for (final v in [
          ...IdleLines.voices.values,
          ...IdleLines.bySpecies.values,
        ])
          ...v.lines.values.expand((l) => l),
        for (final m in PetMood.values) ...?PetLines.forMood(m),
      ];
      expect(
        all.where(
          (l) => RegExp(
            'さみしかった|おそかった|いかないで|まってたんだから|わすれ|ひどい|きらい(?!じゃない)|なんで',
          ).hasMatch(l),
        ),
        isEmpty,
      );
    });

    test('性格・時間帯・なかよし度でセリフが変わる', () {
      List<String> musing(Personality p, Closeness c) => IdleTalk.lines(
        IdleContext(personality: p, closeness: c, time: IdleTime.day),
        IdleTopic.musing,
      );
      expect(
        musing(Personality.easygoing, Closeness.friend),
        isNot(equals(musing(Personality.friendly, Closeness.friend))),
      );
      // 出会ったばかりは、よそよそしいひとりごとが混ざる
      expect(
        musing(Personality.friendly, Closeness.stranger),
        containsAll(IdleLines.musingShy),
      );
      expect(
        musing(Personality.friendly, Closeness.bestFriend),
        isNot(contains(IdleLines.musingShy.first)),
      );
      final morning = IdleTalk.lines(
        const IdleContext(
          personality: Personality.cool,
          closeness: Closeness.friend,
          time: IdleTime.morning,
        ),
        IdleTopic.time,
      );
      final night = IdleTalk.lines(
        const IdleContext(
          personality: Personality.cool,
          closeness: Closeness.friend,
          time: IdleTime.night,
        ),
        IdleTopic.time,
      );
      expect(morning.toSet().intersection(night.toSet()), isEmpty);
    });

    test('間隔は 20〜60 秒・おでむかえは 8 時間以上あいたとき・3 日以上は「ひさしぶり」', () {
      final r = Random(3);
      for (var i = 0; i < 200; i++) {
        final d = IdleRules.nextGap(r);
        expect(d.inSeconds, inInclusiveRange(20, 60));
      }
      expect(IdleRules.shouldGreet(null), isFalse);
      expect(IdleRules.shouldGreet(const Duration(hours: 7)), isFalse);
      expect(IdleRules.shouldGreet(const Duration(hours: 8)), isTrue);
      final long = IdleTalk.lines(
        _ctx.copyAway(const Duration(days: 4)),
        IdleTopic.greet,
      );
      expect(long, containsAll(IdleLines.longAway));
      final short = IdleTalk.lines(
        _ctx.copyAway(const Duration(hours: 9)),
        IdleTopic.greet,
      );
      expect(short, isNot(contains(IdleLines.longAway.first)));
    });

    test('いまのデータから作る：自分は住人に入れない・受け取っていない素材は話さない', () {
      final me = pet('a', 'sanpodori', name: 'ぴよすけ', partner: true);
      final c = idleContextFrom(
        pet: me,
        pets: [
          me,
          pet('b', 'arukinoko', name: 'しめじろう'),
        ],
        finds: [
          rec('b', 'しめじろう', 'kinoko', area: 'forest'),
          rec('a', 'ぴよすけ', 'hane'),
          rec('a', 'ぴよすけ', 'clover4', claimed: false),
        ],
        island: const IslandState(unlocked: {'meadow', 'forest'}),
        phase: DayPhase.evening,
        sleeping: false,
      );
      expect(c.residents.map((r) => r.name), ['しめじろう']);
      expect(c.finds.map((f) => f.materialName), ['きのこ', 'ふわふわの羽']);
      expect(c.finds.map((f) => f.byMe), [false, true]);
      expect(c.favoriteFood, 'きのみ');
      expect(c.personality, Personality.friendly);
      expect(c.time, IdleTime.evening);
      expect(c.hasUnexplored, isTrue);
      final all = [
        for (final t in IdleTopic.values) ...IdleTalk.lines(c, t),
      ].join();
      expect(all, isNot(contains('よつばのクローバー')));
      // 好みの決まっていない種族は、食材の話をしない
      final f = pet('c', 'unknown');
      expect(
        idleContextFrom(
          pet: f,
          pets: [f],
          finds: const [],
          island: const IslandState(),
          phase: DayPhase.day,
          sleeping: false,
        ).favoriteFood,
        isNull,
      );
    });

    test('前に見た時刻：開発用データは別のキー（ふだんの記録を変えない）', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final normal = HomePresence(prefs, dev: false);
      final dev = HomePresence(prefs, dev: true);
      final t0 = DateTime(2026, 12, 11, 8);
      expect(normal.arrive(t0), isNull);
      expect(
        normal.arrive(t0.add(const Duration(hours: 10))),
        const Duration(hours: 10),
      );
      expect(dev.arrive(t0.add(const Duration(days: 5))), isNull);
      expect(
        prefs.getString('home_last_seen_at'),
        t0.add(const Duration(hours: 10)).toIso8601String(),
      );
    });
  });

  group('Phase 4g：タイマー', () {
    testWidgets('間隔ごとに 1 回・止めたら動かない・止める理由があれば待ってから確かめる', (tester) async {
      var beats = 0;
      var can = true;
      final s = IdleScheduler(
        canRun: () => can,
        onBeat: () => beats++,
        gap: () => const Duration(seconds: 30),
      );
      s.start();
      await tester.pump(const Duration(seconds: 29));
      expect(beats, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(beats, 1);
      can = false;
      await tester.pump(const Duration(seconds: 30));
      expect(beats, 1);
      can = true;
      await tester.pump(IdleRules.retry);
      expect(beats, 2);
      // 操作で数えなおす
      await tester.pump(const Duration(seconds: 20));
      s.restart();
      await tester.pump(const Duration(seconds: 20));
      expect(beats, 2);
      await tester.pump(const Duration(seconds: 10));
      expect(beats, 3);
      s.stop();
      expect(s.pending, isFalse);
      await tester.pump(const Duration(minutes: 5));
      expect(beats, 3);
    });
  });

  group('Phase 4g：ホームで', () {
    late FakeClock clock;
    setUp(() => clock = FakeClock(DateTime(2026, 12, 11, 12))..install());
    tearDown(() => clock.uninstall());

    Future<ProviderContainer> pumpHome(
      WidgetTester tester, {
      Map<String, Object> prefs = const {},
      bool reduceMotion = false,
    }) async {
      mockAdsPlatformChannel();
      final p = await preparePrefs({
        'onboarding_completed': true,
        'intro_shown': true,
        'pet_data': jsonEncode({
          'id': 'pet_001',
          'name': 'ぴよすけ',
          'exp': 6,
          'stage': 1,
        }),
        ...prefs,
      });
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(p),
            healthRepositoryProvider.overrideWithValue(
              FakeHealthRepository(steps: 3500),
            ),
            dayPhaseOverrideProvider.overrideWith((ref) => DayPhase.day),
          ],
          child: MaterialApp(
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(c).copyWith(disableAnimations: reduceMotion),
              child: child!,
            ),
            home: const HomeScreen(),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      if (find.text('やったー！').evaluate().isNotEmpty) {
        await tester.tap(find.text('やったー！'));
        await tester.pump(const Duration(milliseconds: 300));
      }
      return ProviderScope.containerOf(tester.element(find.byType(LivelyPet)));
    }

    void request(ProviderContainer c, [IdleTopic? topic]) => c
        .read(idleDevRequestProvider.notifier)
        .update((r) => IdleDevRequest((r?.seq ?? 0) + 1, topic));

    Future<void> close(WidgetTester tester) async {
      // 画面を破棄すると、タイマーも止まる（止まっていなければテストが失敗する）
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
    }

    testWidgets('開発メニューから：すぐにふるまい、吹き出しにセリフが出る', (tester) async {
      final c = await pumpHome(tester);
      // 起動のときの、おみやげの反応が終わってから（反応の途中には割り込まない）
      await tester.pump(const Duration(seconds: 7));
      request(c, IdleTopic.notes);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump(const Duration(milliseconds: 300));
      final beat = c.read(idleLastBeatProvider);
      expect(beat?.topic, IdleTopic.notes);
      expect(find.text(beat!.line), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('撮影用：ホームの開発メニューの印をかくせる（設定のボタンは残る）', (tester) async {
      final c = await pumpHome(tester);
      expect(find.byTooltip('開発メニュー'), findsOneWidget);
      c.read(hideDevMarksProvider.notifier).state = true;
      await tester.pump();
      expect(find.byTooltip('開発メニュー'), findsNothing);
      expect(find.byTooltip('設定'), findsOneWidget);
      await close(tester);
    });

    testWidgets('ふつうの間隔：20 秒より前は何もしない・60 秒までに 1 回', (tester) async {
      final c = await pumpHome(tester);
      await tester.pump(const Duration(seconds: 19));
      expect(c.read(idleLastBeatProvider), isNull);
      await tester.pump(const Duration(seconds: 42));
      expect(c.read(idleLastBeatProvider), isNotNull);
      await close(tester);
    });

    testWidgets('なでた直後は、自発的なふるまいをしない（操作への反応が優先）', (tester) async {
      final c = await pumpHome(tester);
      c.read(idleFastProvider.notifier).state = true;
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byType(LivelyPet));
      await tester.pump(const Duration(milliseconds: 500));
      // 間隔（5〜10 秒）が来ても、なでてから 12 秒はしない
      await tester.pump(const Duration(seconds: 11));
      expect(c.read(idleLastBeatProvider), isNull);
      await tester.pump(const Duration(seconds: 20));
      expect(c.read(idleLastBeatProvider), isNotNull);
      await close(tester);
    });

    testWidgets('ダイアログ・全画面広告の間は止め、閉じたらふるまう', (tester) async {
      final c = await pumpHome(tester);
      final ctx = tester.element(find.byType(LivelyPet));
      showDialog<void>(
        context: ctx,
        builder: (_) => const AlertDialog(content: Text('テスト')),
      );
      await tester.pump(const Duration(milliseconds: 300));
      request(c);
      await tester.pump(const Duration(seconds: 5));
      expect(c.read(idleLastBeatProvider), isNull);
      Navigator.of(ctx).pop();
      await tester.pump(const Duration(milliseconds: 300));
      // 広告
      final gate = c.read(fullScreenAdGateProvider);
      expect(gate.tryAcquire(), isTrue);
      await tester.pump(const Duration(seconds: 5));
      expect(c.read(idleLastBeatProvider), isNull);
      gate.release();
      await tester.pump(const Duration(seconds: 2));
      expect(c.read(idleLastBeatProvider), isNotNull);
      await close(tester);
    });

    testWidgets('ほかのタブ・バックグラウンドの間は止める', (tester) async {
      final c = await pumpHome(tester);
      await tester.tap(find.text('図鑑').last);
      await tester.pump(const Duration(milliseconds: 300));
      request(c);
      await tester.pump(const Duration(seconds: 5));
      expect(c.read(idleLastBeatProvider), isNull);
      await tester.tap(find.text('ホーム').last);
      await tester.pump(const Duration(milliseconds: 300));
      request(c);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 120));
      expect(c.read(idleLastBeatProvider), isNull);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 2));
      expect(c.read(idleLastBeatProvider), isNotNull);
      await close(tester);
    });

    testWidgets('久しぶりに開いた：おでむかえする（前に見た時刻は端末の設定）', (tester) async {
      final c = await pumpHome(
        tester,
        prefs: {
          'home_last_seen_at': DateTime(2026, 12, 10, 8).toIso8601String(),
        },
      );
      // 起動時に届いたおみやげの大よろこびが先（操作への反応と同じく、落ちついてから）
      await tester.pump(const Duration(seconds: 15));
      expect(c.read(idleLastBeatProvider)?.topic, IdleTopic.greet);
      await close(tester);
    });

    testWidgets('動きを減らす設定：ふるまっても落ちない（記号とセリフだけ）', (tester) async {
      final c = await pumpHome(tester, reduceMotion: true);
      for (final t in [
        IdleTopic.yawn,
        IdleTopic.nap,
        IdleTopic.lookAround,
        IdleTopic.hop,
      ]) {
        request(c, t);
        await tester.pump(const Duration(milliseconds: 1100));
        await tester.pump(const Duration(seconds: 2));
      }
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('おひるね中になでると、すぐ起きる', (tester) async {
      final c = await pumpHome(tester);
      // 起動のときの、おみやげの反応が終わってから（反応の途中には割り込まない）
      await tester.pump(const Duration(seconds: 7));
      request(c, IdleTopic.nap);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Z z'), findsOneWidget);
      await tester.tap(find.byType(LivelyPet));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Z z'), findsNothing);
      await close(tester);
    });

    testWidgets('ホームから ちいさな目標 を開ける', (tester) async {
      await pumpHome(tester);
      // 起動時のお知らせ（SnackBar）が入口に重なっていることがあるので消す
      for (final m in tester.stateList<ScaffoldMessengerState>(
        find.byType(ScaffoldMessenger),
      )) {
        m.clearSnackBars();
      }
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('home-achievements')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AchievementsScreen), findsOneWidget);
      expect(find.byKey(const Key('achievements')), findsOneWidget);
      await close(tester);
    });

    // Phase 4 総合確認（報告書 91）
    testWidgets('入口には「目標」の文字も出す', (tester) async {
      await pumpHome(tester);
      expect(
        find.descendant(
          of: find.byKey(const Key('home-achievements')),
          matching: find.text('目標'),
        ),
        findsOneWidget,
      );
      await close(tester);
    });
  });

  testWidgets('ペットの見た目を作り直しても、操作は新しいほうに届く（古いほうが外さない）', (tester) async {
    final ctl = LivelyPetController();
    Widget host(String id) => ProviderScope(
      child: MaterialApp(
        home: Center(
          child: LivelyPet(
            key: ValueKey(id),
            pet: pet(id, 'sanpodori', stage: GrowthStage.child),
            expression: PetExpression.normal,
            controller: ctl,
          ),
        ),
      ),
    );
    await tester.pumpWidget(host('a'));
    await tester.pumpWidget(host('b'));
    ctl.idle(IdleMotion.nap);
    await tester.pump(const Duration(milliseconds: 100));
    expect(ctl.napping, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  group('Phase 4h：プロフィール', () {
    test('いまあるマスターデータから集める（初期 3 種族）', () {
      final s = SpeciesProfile.of('sanpodori');
      expect(s.personality, Personality.friendly);
      expect(s.loves, ['kinomi']);
      expect(s.mehs, ['ninjin']);
      expect(s.ability?.name, 'くいしんぼうの鼻');
      expect(s.favoriteArea, 'meadow');
      expect(s.goodWith, ['ashipo']);
      // よみちぼしは公開前（画面には出さない。下の「相性の相手」のテスト）
      expect(s.bumpyWith, ['arukinoko', 'yomichiboshi']);
      expect(s.intro, SpeciesCatalog.byId('sanpodori').description);
      final a = SpeciesProfile.of('arukinoko');
      expect(a.loves, ['ninjin']);
      expect(a.bumpyWith, ['sanpodori', 'chizurin']);
      expect(a.favoriteArea, 'forest');
      expect(a.hint, Personality.easygoing.hint);
    });

    test('11 種族すべて、プロフィールの項目がそろっている（Phase 4i）', () {
      for (final s in SpeciesCatalog.all) {
        final f = SpeciesProfile.of(s.id);
        expect(f.loves, hasLength(1), reason: s.id);
        expect(f.mehs, hasLength(1), reason: s.id);
        expect(f.abilityPending, isFalse, reason: s.id);
        expect(f.favoriteArea, isNotNull, reason: s.id);
        expect([...f.goodWith, ...f.bumpyWith], isNotEmpty, reason: s.id);
        expect(f.hint, isNotEmpty, reason: s.id);
        for (final t in [f.intro, for (final b in s.branches) b.name]) {
          expect(t, isNot(contains('未定')), reason: s.id);
          expect(t, isNot(contains('候補')), reason: s.id);
        }
      }
    });

    test('見せてよい範囲：見つけた種族・開いたエリア・見つけたすがただけ', () {
      final r = ProfileReveal(
        discoveries: {
          DiscoveryKey.species('sanpodori'),
          DiscoveryKey.stage('sanpodori', GrowthStage.egg, null),
          DiscoveryKey.stage('sanpodori', GrowthStage.baby, null),
        },
        unlockedAreas: const {'meadow'},
      );
      expect(r.species('sanpodori'), isTrue);
      expect(r.species('ashipo'), isFalse);
      expect(r.area('forest'), isFalse);
      expect(r.bestForm(SpeciesCatalog.byId('sanpodori')), (
        GrowthStage.baby,
        null,
      ));
      expect(r.bestForm(SpeciesCatalog.byId('ashipo')), (
        GrowthStage.egg,
        null,
      ));
    });

    Future<void> pumpProfile(
      WidgetTester tester,
      Widget screen, {
      required Set<String> found,
      required Set<String> areas,
      List<PetGrowth> pets = const [],
      Size size = const Size(390, 1400),
      double textScale = 1,
    }) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            discoveriesProvider.overrideWithValue(found),
            islandProvider.overrideWithValue(IslandState(unlocked: areas)),
            boostsProvider.overrideWithValue(const []),
            petsProvider.overrideWithValue(pets),
          ],
          child: MaterialApp(
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(
                c,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: screen,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    String row(WidgetTester tester, String id) => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(Key('profile-$id')),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data)
        .join('|');

    testWidgets('なかまから：個体の名前・なかよし度と、種族の情報。未発見の種族・エリアは ？？？', (tester) async {
      final p = pet(
        'x',
        'arukinoko',
        name: 'しめじろう',
        affinity: 31,
        stage: GrowthStage.baby,
      );
      await pumpProfile(
        tester,
        const ProfileScreen(speciesId: 'arukinoko', petId: 'x'),
        found: {DiscoveryKey.species('arukinoko')},
        areas: const {'meadow'},
        pets: [p],
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('profile-name')), findsOneWidget);
      expect(find.text('しめじろう'), findsWidgets);
      expect(find.textContaining('31（仲良し）'), findsOneWidget);
      expect(row(tester, 'personality'), contains('マイペース'));
      expect(row(tester, 'loves'), contains('にんじん'));
      expect(row(tester, 'mehs'), contains('おさかな'));
      expect(row(tester, 'ability'), contains('もりのはかせ'));
      // きのこの森はまだ開いていない・さんぽどりはまだ見つけていない
      expect(row(tester, 'area'), contains('？？？'));
      expect(row(tester, 'area'), isNot(contains('きのこの森')));
      expect(row(tester, 'bumpy'), contains('？？？'));
      expect(row(tester, 'bumpy'), isNot(contains('さんぽどり')));
      expect(row(tester, 'hint'), contains('3 回'));
    });

    testWidgets('見つけたら名前が出る。たまごのあいだは性格は ？？？', (tester) async {
      final p = pet('x', 'sanpodori', name: 'ぴよすけ', stage: GrowthStage.egg);
      await pumpProfile(
        tester,
        const ProfileScreen(speciesId: 'sanpodori', petId: 'x'),
        found: {
          DiscoveryKey.species('sanpodori'),
          DiscoveryKey.species('ashipo'),
          DiscoveryKey.species('arukinoko'),
        },
        areas: const {'meadow', 'forest'},
        pets: [p],
      );
      expect(row(tester, 'good'), contains('あしぽ'));
      expect(row(tester, 'bumpy'), contains('あるきのこ'));
      expect(row(tester, 'area'), contains('はじまりの草原'));
      expect(row(tester, 'personality'), contains('？？？'));
      expect(find.byKey(const Key('profile-hint')), findsNothing);
    });

    testWidgets('図鑑から：種族の情報だけ（なかよし度は出さない）・開いていないエリアは ？？？', (tester) async {
      await pumpProfile(
        tester,
        const ProfileScreen(speciesId: 'fairy'),
        found: {DiscoveryKey.species('fairy')},
        areas: const {'meadow'},
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('profile-affinity')), findsNothing);
      expect(row(tester, 'loves'), contains('きのみ'));
      expect(row(tester, 'ability'), contains('はなのまほう'));
      expect(row(tester, 'area'), contains('？？？'));
      expect(row(tester, 'area'), isNot(contains('きのこの森')));
      expect(row(tester, 'intro'), contains('妖精'));
      // 相性：公開中の種族は ？？？、公開前の種族（小人）は いることも出さない
      expect(row(tester, 'good'), contains('？？？'));
      expect(row(tester, 'bumpy'), contains('まだ わからない'));
    });

    testWidgets('小さい画面・文字 2 倍でもはみ出さない（なかま・図鑑）', (tester) async {
      final p = pet(
        'x',
        'sanpodori',
        name: 'とても ながい なまえの ぴよすけ',
        affinity: 60,
        stage: GrowthStage.adult,
      );
      for (final screen in [
        const ProfileScreen(speciesId: 'sanpodori', petId: 'x'),
        const ProfileScreen(speciesId: 'arukinoko'),
      ]) {
        await pumpProfile(
          tester,
          screen,
          found: {
            DiscoveryKey.species('sanpodori'),
            DiscoveryKey.species('ashipo'),
            DiscoveryKey.species('arukinoko'),
          },
          areas: const {'meadow', 'forest'},
          pets: [p],
          size: const Size(320, 568),
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -3000),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
      }
    });
  });
}

extension on IdleContext {
  IdleContext copyAway(Duration away) => IdleContext(
    personality: personality,
    closeness: closeness,
    time: time,
    away: away,
  );
}
