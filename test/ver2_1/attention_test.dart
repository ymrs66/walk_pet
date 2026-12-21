// Ver.2.1 Step 1：大事な用件の強調（成長先の選択）・パートナー以外の進化の演出（報告書 165）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/presentation/screens/game/egg_select_screen.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/home/attention.dart';
import 'package:walk_pet/domain/home/home_events.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/presentation/providers/ad_providers.dart';
import 'package:walk_pet/presentation/providers/attention_provider.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/branch_select_screen.dart';
import 'package:walk_pet/presentation/screens/game/evolution_overlay.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import '../phase4/audio_service_test.dart' show FakeAudioBackend;

PetGrowth _p(
  String id, {
  String created = '2026-12-01',
  bool partner = false,
  GrowthStage stage = GrowthStage.child,
  GrowthStage? seen,
  int energy = 20000,
}) => PetGrowth(
  id: id,
  speciesId: 'sanpodori',
  name: id,
  stage: stage,
  branch: stage.index >= GrowthStage.adult.index ? 'genki' : null,
  energy: energy,
  affinity: 0,
  stageSeen: seen ?? stage,
  isPartner: partner,
  form: 'normal',
  createdAt: created,
);

void main() {
  group('強調の決まり', () {
    final now = DateTime(2026, 12, 21, 12);
    AttentionRecord r(int plays, int minutesAgo, {bool seen = false}) =>
        AttentionRecord(
          plays: plays,
          lastAt: now.subtract(Duration(minutes: minutesAgo)),
          seen: seen,
        );

    test('はじめては光る。2 回目は 30 分あけて。3 回目はない', () {
      expect(AttentionRules.canPlay(null, now), isTrue);
      expect(AttentionRules.canPlay(r(1, 29), now), isFalse);
      expect(AttentionRules.canPlay(r(1, 30), now), isTrue);
      expect(AttentionRules.canPlay(r(2, 600), now), isFalse);
      expect(
        AttentionRules.nextAt(r(1, 10)),
        now.add(const Duration(minutes: 20)),
      );
      expect(AttentionRules.nextAt(r(2, 10)), isNull);
    });

    test('確認したら光らせず、印も出さない。時計を戻したら光らせない', () {
      expect(AttentionRules.canPlay(r(0, 600, seen: true), now), isFalse);
      expect(AttentionRules.showMark(r(1, 0, seen: true)), isFalse);
      expect(AttentionRules.showMark(r(2, 0)), isTrue);
      expect(AttentionRules.showMark(null), isTrue);
      expect(AttentionRules.canPlay(r(1, -60), now), isFalse);
    });

    test('保存の形：読めない値は「まだ光っていない」', () {
      final m = {
        'branch:a:adult': r(1, 5),
        'branch:b:adult': r(2, 9, seen: true),
      };
      final back = AttentionRules.decode(AttentionRules.encode(m));
      expect(back['branch:a:adult']!.plays, 1);
      expect(back['branch:b:adult']!.seen, isTrue);
      expect(
        back['branch:a:adult']!.lastAt!.isAtSameMomentAs(
          m['branch:a:adult']!.lastAt!,
        ),
        isTrue,
      );
      expect(AttentionRules.decode('こわれた'), isEmpty);
      expect(AttentionRules.decode('[1,2]'), isEmpty);
      expect(AttentionRules.decode('{"k":"x"}')['k']!.plays, 0);
      expect(AttentionRules.decode('{"k":{"p":-3,"t":5}}')['k']!.plays, 0);
    });
  });

  group('用件の一覧', () {
    test('成長先を選べる子だけ。迎えた順で、パートナーを替えても動かない', () {
      final pets = [
        _p('c', created: '2026-12-03', partner: true),
        _p('a', created: '2026-12-01'),
        _p('x', created: '2026-12-02', stage: GrowthStage.adult),
        _p('b', created: '2026-12-01'),
        _p('y', created: '2026-11-30', energy: 100),
      ];
      final e = HomeEvents.branchReady(pets);
      expect(e.map((x) => x.petId), ['a', 'b', 'c']);
      expect(e.first.key, 'branch:a:adult');
      expect(e.first.kind, HomeEventKind.branch);
      final swapped = [
        for (final p in pets)
          PetGrowth(
            id: p.id,
            speciesId: p.speciesId,
            name: p.name,
            stage: p.stage,
            branch: p.branch,
            energy: p.energy,
            affinity: 0,
            stageSeen: p.stageSeen,
            isPartner: p.id == 'a',
            form: 'normal',
            createdAt: p.createdAt,
          ),
      ];
      expect(HomeEvents.branchReady(swapped).map((x) => x.petId), [
        'a',
        'b',
        'c',
      ]);
    });

    test('進化の演出：パートナーが先、次は迎えた順', () {
      final pets = [
        _p(
          'a',
          created: '2026-12-01',
          stage: GrowthStage.child,
          seen: GrowthStage.baby,
        ),
        _p(
          'p',
          created: '2026-12-05',
          partner: true,
          stage: GrowthStage.baby,
          seen: GrowthStage.egg,
        ),
        _p('b', created: '2026-12-02', stage: GrowthStage.adult),
        _p(
          'c',
          created: '2026-12-03',
          stage: GrowthStage.adult,
          seen: GrowthStage.child,
        ),
      ];
      expect(HomeEvents.evolutionQueue(pets).map((x) => x.id), ['p', 'a', 'c']);
    });
  });

  group('記録', () {
    test('光る前に 1 回と保存する・確認・片づけ・初期化', () async {
      final clock = FakeClock(DateTime(2026, 12, 21, 12))..install();
      addTearDown(clock.uninstall);
      final prefs = await preparePrefs();
      final c = createContainer(
        prefs: prefs,
        health: FakeHealthRepository(steps: 0),
      );
      final a = c.read(attentionProvider.notifier);
      expect(await a.begin('k'), isTrue);
      expect(prefs.getString('attention_v1'), contains('"p":1'));
      expect(await a.begin('k'), isFalse, reason: '30 分たっていない');
      clock.advance(const Duration(minutes: 31));
      expect(await a.begin('k'), isTrue);
      clock.advance(const Duration(hours: 5));
      expect(await a.begin('k'), isFalse, reason: '2 回まで');
      await a.begin('other');
      await a.confirm('other');
      expect(c.read(attentionProvider)['other']!.seen, isTrue);
      await a.prune({'other'});
      expect(c.read(attentionProvider).keys, ['other']);
      // 作りなおしても残る（再起動）
      final c2 = createContainer(
        prefs: prefs,
        health: FakeHealthRepository(steps: 0),
      );
      expect(c2.read(attentionProvider)['other']!.seen, isTrue);
      await c2.read(attentionProvider.notifier).reset();
      expect(prefs.getString('attention_v1'), isNull);
    });
  });

  group('画面', () {
    late ProviderContainer c;
    late FakeClock clock;
    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;

    Future<void> settle(WidgetTester t, [int n = 8]) async {
      for (var i = 0; i < n; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    var gen = 0;
    Widget shell({bool still = false}) => UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        builder: (c, w) => MediaQuery(
          data: MediaQuery.of(c).copyWith(disableAnimations: still),
          child: w!,
        ),
        home: GameHomeShell(
          key: ValueKey(gen),
          adsReady: false,
          onWatchRewarded: () async {},
          onShowSouvenirs: () async {},
          onRequestPermission: () async {},
        ),
      ),
    );

    /// ほかの子を、育てている子として足す（[stage]・見た段階・迎えた日を決める）
    Future<String> addPet(
      String speciesId, {
      required GrowthStage stage,
      GrowthStage? seen,
      required String created,
    }) async {
      await store().debugAddResident(speciesId);
      final db = store().db.rawDatabase;
      final row = (await db.query(
        'pets',
        where: 'is_partner = 0',
        orderBy: 'rowid DESC',
        limit: 1,
      )).first;
      final cfg = GrowthConfig.of(speciesId);
      await db.update(
        'pets',
        {
          'growth_stage': stage.name,
          'stage_seen': (seen ?? stage).name,
          'branch': stage.index >= GrowthStage.adult.index
              ? row['branch']
              : null,
          'energy': stage == GrowthStage.child
              ? cfg.threshold(GrowthStage.adult)
              : cfg.threshold(stage),
          'created_at': created,
        },
        where: 'id = ?',
        whereArgs: [row['id']],
      );
      await store().debugCalmPet(null); // 画面へ知らせる
      return row['id'] as String;
    }

    Future<void> open(
      WidgetTester t, {
      Future<void> Function()? before,
      bool still = false,
    }) async {
      mockAdsPlatformChannel();
      clock = FakeClock(DateTime(2026, 12, 21, 12))..install();
      addTearDown(clock.uninstall);
      await t.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.runAsync(() async {
        c = await createDbContainer(
          prefs: await preparePrefs({
            'onboarding_completed': true,
            'intro_shown': true,
            // 2 匹目の説明（Ver.2.1 Step 3）は見たことにする（このテストでは見ない）
            'hints_seen': ['partner'],
          }),
          health: FakeHealthRepository(steps: 0),
          locations: await tempLocations(),
          overrides: [
            audioBackendProvider.overrideWithValue(FakeAudioBackend()),
          ],
        );
        await store().debugSetGrowth(GrowthStage.adult, 'genki');
        await store().markAchievementsSeen();
        await before?.call();
        await store().markAchievementsSeen();
      });
      await t.pumpWidget(shell(still: still));
      await settle(t, 4);
    }

    /// 少しずつ時間を進める（演出の画面が組み立てられるように）
    Future<void> pumpFor(WidgetTester t, Duration d) async {
      for (var i = 0; i < d.inMilliseconds ~/ 100; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    /// 画面を作りなおす（アプリを開きなおしたときと同じ）。
    /// ProviderScope は外さない（外すと、riverpod の更新の待ちが前の Scope に残ってしまう）
    Future<void> reopen(WidgetTester t, {bool still = false}) async {
      gen++;
      await t.pumpWidget(shell(still: still));
      await settle(t, 4);
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
      await t.runAsync(() => closeDbContainer(c));
    }

    final playing = find.byKey(const Key('attention-playing'));
    final still = find.byKey(const Key('attention-still'));
    final mark = find.byKey(const Key('home-call-mark'));
    final call = find.byKey(const Key('home-call'));
    AttentionRecord? rec(String petId) =>
        c.read(attentionProvider)[HomeEvents.branchKey(petId)];

    /// 光りはじめるまで待つ（1 秒）→ 光っていることを確かめる → 5 秒で終わる
    Future<void> expectOneGlow(WidgetTester t, Finder f) async {
      await t.pump(const Duration(milliseconds: 1100));
      await settle(t, 2);
      expect(f, findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await settle(t, 2);
      expect(f, findsNothing);
    }

    Future<void> partnerReady() async {
      await store().debugSetGrowth(GrowthStage.child, null);
      await store().debugAddEnergy(20000);
    }

    testWidgets('パートナーが選べる：2 回まで光り、30 分あける。印は残る', (t) async {
      await open(t, before: partnerReady);
      final id = store().snapshot.growth.id;
      expect(find.text('進化のときが来たよ！ どちらに育てる？'), findsOneWidget);
      expect(playing, findsNothing, reason: '見えてから 1 秒待つ');
      await expectOneGlow(t, playing);
      expect(rec(id)!.plays, 1);
      expect(mark, findsOneWidget, reason: '光りおわっても「！」は残る');
      expect(call, findsOneWidget);
      // 開きなおしても、30 分たつまでは光らない（何度でも）
      for (var i = 0; i < 5; i++) {
        clock.advance(const Duration(minutes: 5));
        await reopen(t);
        await t.pump(const Duration(seconds: 2));
        expect(playing, findsNothing);
      }
      clock.advance(const Duration(minutes: 6));
      await reopen(t);
      await expectOneGlow(t, playing);
      expect(rec(id)!.plays, 2);
      // 3 回目はない
      for (var i = 0; i < 3; i++) {
        clock.advance(const Duration(hours: 2));
        await reopen(t);
        await t.pump(const Duration(seconds: 2));
        expect(playing, findsNothing);
      }
      expect(rec(id)!.plays, 2);
      expect(mark, findsOneWidget);
      await close(t);
    });

    testWidgets('途中で止まった回も 1 回。続きから光りなおさない', (t) async {
      await open(t, before: partnerReady);
      final id = store().snapshot.growth.id;
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 1100));
        await settle(t, 1);
        if (i == 0) expect(playing, findsOneWidget);
        // ほかの画面が重なる → 止まる → 戻っても続きはない
        final nav = Navigator.of(t.element(find.byType(GameHomeShell)));
        showDialog<void>(
          context: nav.context,
          builder: (_) => const AlertDialog(title: Text('操作中')),
        );
        await settle(t, 2);
        expect(playing, findsNothing);
        nav.pop();
        await settle(t, 2);
        await t.pump(const Duration(seconds: 2));
        expect(playing, findsNothing);
      }
      expect(rec(id)!.plays, 1);
      await close(t);
    });

    testWidgets('たまごを迎えられる（Step 4）：1 回光って「！」。押すと たまご選び。もう光らない', (t) async {
      await open(
        t,
        before: () => store().debugSetGrowth(GrowthStage.adult, 'genki'),
      );
      final key = HomeEvents.eggKey(store().snapshot.pets.length);
      expect(find.text('新しいたまごをむかえられるよ'), findsOneWidget);
      expect(mark, findsOneWidget);
      await expectOneGlow(t, playing);
      expect(c.read(attentionProvider)[key]!.plays, 1);
      await t.tap(call);
      await settle(t, 8);
      expect(find.byType(EggSelectScreen), findsOneWidget);
      expect(c.read(attentionProvider)[key]!.seen, isTrue);
      Navigator.of(t.element(find.byType(EggSelectScreen))).pop();
      await settle(t, 8);
      expect(call, findsOneWidget, reason: '迎えるまで帯は残る');
      expect(mark, findsNothing);
      clock.advance(const Duration(hours: 3));
      await reopen(t);
      await t.pump(const Duration(seconds: 2));
      expect(playing, findsNothing, reason: '見たら、もう光らない');
      await close(t);
    });

    testWidgets('押して見たら光らない。選ぶまで帯は残る。選ぶと消える', (t) async {
      await open(t, before: partnerReady);
      final id = store().snapshot.growth.id;
      await t.tap(call);
      await settle(t, 8);
      expect(find.byType(BranchSelectScreen), findsOneWidget);
      expect(rec(id)!.seen, isTrue);
      Navigator.of(t.element(find.byType(BranchSelectScreen))).pop();
      await settle(t, 8);
      expect(call, findsOneWidget, reason: '選ぶまで残る');
      expect(mark, findsNothing);
      clock.advance(const Duration(hours: 3));
      await reopen(t);
      await t.pump(const Duration(seconds: 2));
      expect(playing, findsNothing);
      // 選ぶ
      await t.tap(call);
      await settle(t, 8);
      await t.tap(find.text('げんきどり'));
      await settle(t, 2);
      await t.tap(find.text('げんきどりに育てる'));
      await settle(t, 4);
      await t.tap(find.text('これにする'));
      await settle(t, 6);
      for (var i = 0; i < 20 && evolutionShowing.value; i++) {
        await t.pump(const Duration(seconds: 1));
        await t.tapAt(const Offset(195, 400));
        await settle(t, 3);
      }
      await settle(t, 8);
      expect(store().snapshot.growth.stage, GrowthStage.adult);
      // 進化の帯は消え、たまごの帯に替わる（Ver.2.1 Step 4：たまごも用件。「！」が付く）
      expect(find.text('進化のときが来たよ！ どちらに育てる？'), findsNothing);
      expect(find.text('新しいたまごをむかえられるよ'), findsOneWidget);
      expect(mark, findsOneWidget);
      await settle(t, 4);
      expect(rec(id), isNull, reason: '用が済んだ記録は片づける');
      await close(t);
    });

    testWidgets('パートナー以外の子：名前で知らせ、押すとその子に切り替わる。ほかの子は変えない', (t) async {
      late String b;
      await open(
        t,
        before: () async {
          b = await addPet(
            'ashipo',
            stage: GrowthStage.child,
            created: '2027-01-01',
          );
        },
      );
      final partner = store().snapshot.growth;
      expect(find.text('てくたが 進化を 待っているよ'), findsOneWidget);
      await expectOneGlow(t, playing);
      expect(rec(b)!.plays, 1);
      // Ver.2.1 Step 3：帯を押すと、まずその子に切り替わる（おさんぽ相棒は替わらない）
      await t.tap(call);
      await settle(t, 8);
      expect(find.text('進化のときが来たよ！ どちらに育てる？'), findsOneWidget);
      expect(store().snapshot.growth.id, partner.id);
      expect(playing, findsNothing, reason: '切り替えても、30 分たつまで光らない');
      await t.tap(call);
      await settle(t, 8);
      expect(find.textContaining('てくたがおとなになろうとしています'), findsOneWidget);
      await t.tap(find.text('かけあしぽ'));
      await settle(t, 2);
      await t.tap(find.text('かけあしぽに育てる'));
      await settle(t, 4);
      await t.tap(find.text('これにする'));
      await settle(t, 6);
      for (var i = 0; i < 20 && evolutionShowing.value; i++) {
        await t.pump(const Duration(seconds: 1));
        await t.tapAt(const Offset(195, 400));
        await settle(t, 3);
      }
      await settle(t, 8);
      final pets = store().snapshot.pets;
      final grown = pets.firstWhere((p) => p.id == b);
      expect(grown.stage, GrowthStage.adult);
      expect(grown.branch, 'kake');
      expect(grown.stageSeen, GrowthStage.adult);
      final same = pets.firstWhere((p) => p.id == partner.id);
      expect(same.isPartner, isTrue);
      expect(same.stage, partner.stage);
      expect(same.branch, partner.branch);
      expect(same.energy, partner.energy);
      expect(find.textContaining('進化を 待っているよ'), findsNothing);
      await close(t);
    });

    testWidgets('2 匹とも選べる：2 匹の名前。1 匹ずつ光り、片方を見ても、もう片方は光る', (t) async {
      late String a, b;
      await open(
        t,
        before: () async {
          b = await addPet(
            'ashipo',
            stage: GrowthStage.child,
            created: '2027-01-02',
          );
          a = await addPet(
            'arukinoko',
            stage: GrowthStage.child,
            created: '2027-01-01',
          );
        },
      );
      expect(find.text('しめじろう・てくたが 進化を 待っているよ'), findsOneWidget);
      await expectOneGlow(t, playing);
      expect(rec(a)!.plays, 1);
      expect(rec(b), isNull, reason: '同時に光るのは 1 つ');
      // Ver.2.1 Step 3：まず、並び順で最初の子（しめじろう）に切り替わる
      await t.tap(call);
      await settle(t, 8);
      expect(find.text('進化のときが来たよ！ どちらに育てる？'), findsOneWidget);
      await t.tap(call);
      await settle(t, 8);
      expect(find.textContaining('しめじろうがおとなに'), findsOneWidget);
      expect(rec(a)!.seen, isTrue);
      Navigator.of(t.element(find.byType(BranchSelectScreen))).pop();
      await settle(t, 8);
      // 見た子があっても、まだ見ていない子のじゃまをしない：選ぶと、次の子が光る
      // 上に出ている目標のお知らせが消えるのを待つ
      await t.pump(const Duration(seconds: 6));
      await settle(t, 4);
      await t.tap(call);
      await settle(t, 8);
      await t.tap(find.text('もりのこ'));
      await settle(t, 2);
      await t.tap(find.text('もりのこに育てる'));
      await settle(t, 4);
      await t.tap(find.text('これにする'));
      await settle(t, 6);
      for (var i = 0; i < 20 && evolutionShowing.value; i++) {
        await t.pump(const Duration(seconds: 1));
        await t.tapAt(const Offset(195, 400));
        await settle(t, 3);
      }
      await settle(t, 8);
      expect(find.text('てくたが 進化を 待っているよ'), findsOneWidget);
      await expectOneGlow(t, playing);
      expect(rec(b)!.plays, 1);
      await close(t);
    });

    testWidgets('パートナー以外の進化の演出も出る。1 匹ずつ、見た子だけ印が付く', (t) async {
      late String a, b;
      await open(
        t,
        before: () async {
          a = await addPet(
            'ashipo',
            stage: GrowthStage.adult,
            seen: GrowthStage.child,
            created: '2027-01-01',
          );
          b = await addPet(
            'arukinoko',
            stage: GrowthStage.child,
            seen: GrowthStage.baby,
            created: '2027-01-02',
          );
        },
      );
      for (var i = 0; i < 40 && !evolutionShowing.value; i++) {
        await settle(t, 1);
      }
      expect(evolutionShowing.value, isTrue);
      await pumpFor(t, const Duration(seconds: 4));
      expect(find.textContaining('てくたは'), findsOneWidget);
      await t.tapAt(const Offset(195, 400));
      await settle(t, 6);
      expect(
        store().snapshot.pets.firstWhere((p) => p.id == a).evolutionPending,
        isFalse,
      );
      expect(
        store().snapshot.pets.firstWhere((p) => p.id == b).evolutionPending,
        isTrue,
      );
      expect(evolutionShowing.value, isFalse, reason: '次の子まで少し間をあける');
      for (var i = 0; i < 40 && !evolutionShowing.value; i++) {
        await settle(t, 1);
      }
      expect(evolutionShowing.value, isTrue);
      await pumpFor(t, const Duration(seconds: 4));
      expect(find.textContaining('しめじろうは'), findsOneWidget);
      await t.tapAt(const Offset(195, 400));
      await settle(t, 8);
      expect(store().snapshot.pets.any((p) => p.evolutionPending), isFalse);
      await close(t);
    });

    testWidgets('動きを減らす設定：動かさずに色と印。回数・確認は同じ', (t) async {
      await open(t, before: partnerReady, still: true);
      final id = store().snapshot.growth.id;
      await expectOneGlow(t, still);
      expect(playing, findsNothing);
      expect(rec(id)!.plays, 1);
      expect(mark, findsOneWidget);
      await t.tap(call);
      await settle(t, 6);
      expect(rec(id)!.seen, isTrue);
      await close(t);
    });

    testWidgets('全画面広告の間は始めない。終わってから光る', (t) async {
      await open(t, before: partnerReady);
      final gate = c.read(fullScreenAdGateProvider);
      gate.tryAcquire();
      await t.pump(const Duration(seconds: 3));
      expect(playing, findsNothing);
      expect(rec(store().snapshot.growth.id), isNull);
      gate.release();
      await settle(t, 2);
      await expectOneGlow(t, playing);
      await close(t);
    });
  });
}
