// Phase 6-3b〜e の画面と選び方：図鑑・発見のお知らせ・「最高の相棒」の演出・つぎのお楽しみ・ひとりごと。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/achievements/achievements.dart';
import 'package:walk_pet/domain/home/next_goals.dart';
import 'package:walk_pet/domain/island/find_notice.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/items/special_items.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/idle_talk.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/presentation/providers/ad_providers.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/evolution_overlay.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/screens/game/profile_screen.dart';
import 'package:walk_pet/presentation/screens/island/island_events_screen.dart';

import '../phase4/audio_service_test.dart' show FakeAudioBackend;
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import '../db/db_test_support.dart';

IslandFindRecord _find({
  int slot = 0,
  String material = 'kinomi_s',
  String pet = 'a',
  String? gift,
  bool claimed = false,
  bool notified = false,
}) => IslandFindRecord(
  date: '2026-12-11',
  slot: slot,
  petId: pet,
  petName: pet == 'a' ? 'ぴよすけ' : 'てくた',
  speciesId: 'sanpodori',
  areaId: 'meadow',
  materialId: material,
  count: material.isEmpty ? 0 : 1,
  story: 'おはなし',
  claimed: claimed,
  giftItem: gift,
  notified: notified,
);

PetGrowth _pet({
  GrowthStage stage = GrowthStage.child,
  int energy = 10000,
  int affinity = 10,
}) => PetGrowth(
  id: 'a',
  speciesId: 'sanpodori',
  name: 'ぴよすけ',
  stage: stage,
  branch: stage.index >= GrowthStage.adult.index ? 'genki' : null,
  energy: energy,
  affinity: affinity,
  stageSeen: stage,
  isPartner: true,
  form: 'normal',
  createdAt: '2026-12-01',
);

void main() {
  group('お知らせの内容', () {
    FindNotice? of(
      List<IslandFindRecord> f, {
      List<String> areas = const [],
      Set<String> known = const {},
    }) => FindNotice.of(finds: f, areas: areas, discoveries: known);

    test('強さ：通常 → 初発見 → めずらしい物・どうぐ → 新エリア', () {
      expect(
        of([_find()], known: {'material:kinomi_s'})!.level,
        NoticeLevel.normal,
      );
      final first = of([_find()])!;
      expect(first.level, NoticeLevel.first);
      expect(first.items.single.isNew, isTrue);
      expect(first.title, 'ぴよすけが ちいさなきのみを 見つけたよ！');
      expect(of([_find(material: 'clover4')])!.level, NoticeLevel.special);
      expect(
        of([_find(material: '', gift: 'lucky_clover')])!.level,
        NoticeLevel.special,
      );
      final area = of([], areas: ['forest'])!;
      expect(area.level, NoticeLevel.area);
      expect(area.title, isNot(contains('森')), reason: 'エリアの名前は演出まで言わない');
    });

    test('見つからない回・受け取りずみ・お知らせずみは出さない', () {
      expect(of([_find(material: '', claimed: true)]), isNull);
      expect(of([_find(claimed: true)]), isNull);
      expect(of([_find(notified: true)]), isNull);
    });

    test('同時の発見は 1 枚にまとめる（3 種類まで・めずらしい物から）', () {
      final n = of([
        _find(),
        _find(slot: 1),
        _find(slot: 2, material: 'tane', pet: 'b'),
        _find(slot: 3, material: 'hane'),
        _find(slot: 4, material: 'clover4'),
      ])!;
      expect(n.finds, hasLength(5));
      expect(n.items, hasLength(3));
      expect(n.items.first.name, 'よつばのクローバー');
      expect(n.more, 1);
      expect(n.finder, isNull);
      expect(n.title, contains('なかまたち'));
    });
  });

  group('つぎのお楽しみ', () {
    List<NextGoal> pick({
      PetGrowth? pet,
      int points = 0,
      List<IslandFindRecord> finds = const [],
      Map<String, int> items = const {},
      List<ActiveBoost> boosts = const [],
      AchievementFacts facts = const AchievementFacts(),
      int day = 0,
      int limit = NextGoals.max,
      bool multi = false,
    }) => NextGoals.pick(
      multi: multi,
      day: day,
      pet: pet ?? _pet(),
      island: IslandState(
        points: points,
        unlocked: {
          for (final a in IslandCatalog.areas)
            if (a.points <= points) a.id,
        },
      ),
      finds: finds,
      specialItems: items,
      boosts: boosts,
      achievements: Achievements.all,
      facts: facts,
      limit: limit,
    );

    test('どうぐの案内：相棒に効くどうぐは名前を出す。島に効くどうぐは出さない（Ver.2.1）', () {
      String text(Map<String, int> items, {bool multi = false}) => pick(
        items: items,
        multi: multi,
      ).firstWhere((g) => g.id == 'item').text;
      expect(text({'boost_shoes': 1}), 'ぴよすけに てくてくシューズを 使えるよ');
      expect(
        text({'boost_shoes': 1}, multi: true),
        'おさんぽ相棒の ぴよすけに てくてくシューズを 使えるよ',
      );
      expect(
        text({'friendship_berry': 1}, multi: true),
        'おさんぽ相棒の ぴよすけに なかよしの実を 使えるよ',
      );
      for (final id in ['magic_compass', 'lucky_clover', 'souvenir_bag']) {
        final t = text({id: 1}, multi: true);
        expect(t, isNot(contains('ぴよすけ')), reason: id);
        expect(t, endsWith('を 使えるよ'));
      }
      // 2 匹以上なら、成長・なかよし度にも相棒の名前
      final g = pick(multi: true);
      expect(g.where((x) => x.id == 'growth' || x.id == 'bond'), isNotEmpty);
      for (final x in g.where((x) => x.id == 'growth' || x.id == 'bond')) {
        expect(x.text, startsWith('ぴよすけ'), reason: x.id);
      }
      // 1 匹のときは、いままでどおり（名前なし）
      for (final x in pick().where((x) => x.id == 'growth' || x.id == 'bond')) {
        expect(x.text, isNot(contains('ぴよすけ')));
      }
    });

    test('2 件：今できること＋次に目指すこと。どうぐを使わずにいても目標が出る', () {
      List<String> ids(List<NextGoal> g) => [for (final x in g) x.id];
      const aims = {'growth', 'area', 'bond', 'achievement'};
      final shoes = {'boost_shoes': 1};
      for (var day = 0; day < 12; day++) {
        final both = ids(pick(day: day, finds: [_find()], items: shoes));
        expect(both.first, 'souvenir');
        expect(aims, contains(both[1]));
        final hold = ids(pick(day: day, items: shoes));
        expect(hold.first, 'item');
        expect(aims, contains(hold[1]));
        // 今できることがなければ、目標を 2 件
        expect(aims.containsAll(ids(pick(day: day))), isTrue);
        expect(ids(pick(day: day)).toSet(), hasLength(2));
        // 狭い画面の 1 件：どうぐで目標を隠さない
        expect(
          aims,
          contains(ids(pick(day: day, items: shoes, limit: 1)).single),
        );
        expect(ids(pick(day: day, finds: [_find()], items: shoes, limit: 1)), [
          'souvenir',
        ]);
      }
    });

    test('達成間近のまま止まった目標があっても、成長・エリア・なかよし度が 6 日以内に回ってくる', () {
      // 図鑑 23/24（いちばん近いまま動かない）・なかよし度 90
      final facts = AchievementFacts(
        discoveries: {
          for (final m in IslandCatalog.materials.take(23)) 'material:${m.id}',
        },
      );
      for (var start = 0; start < 8; start++) {
        final seen = {
          for (var d = start; d < start + 6; d++)
            pick(
              day: d,
              facts: facts,
              pet: _pet(affinity: 90),
              finds: [_find()],
            )[1].id,
        };
        expect(seen, {'growth', 'area', 'bond', 'achievement'});
      }
      expect(
        pick(day: 3).map((g) => g.id),
        pick(day: 3).map((g) => g.id),
        reason: '同じ日は変わらない',
      );
    });

    test('おみやげがいちばん・2 件まで・もうすぐの物を優先', () {
      final g = pick(
        points: 48000,
        finds: [
          _find(),
          _find(slot: 1, material: '', claimed: true),
        ],
        items: {'boost_shoes': 1},
      );
      expect(g.map((x) => x.id), ['souvenir', 'area']);
      expect(g.first.text, contains('1件'));
      expect(pick(items: {'boost_shoes': 1}).first.id, 'item');
    });

    test('育成エネルギー・探索ポイントと書き、「歩」とは書かない。エリアの名前も出さない', () {
      for (final points in [0, 48000, 190000, 990000]) {
        for (final g in pick(points: points, limit: 9)) {
          expect(g.text, isNot(contains('歩')), reason: g.text);
          for (final a in IslandCatalog.areas) {
            expect(g.text, isNot(contains(a.name)));
          }
        }
      }
      final all = pick(points: 48000, limit: 9);
      expect(
        all.firstWhere((g) => g.id == 'area').text,
        contains('探索ポイント あと 2,000'),
      );
      expect(
        all.firstWhere((g) => g.id == 'growth').text,
        contains('育成エネルギー あと 10,000'),
      );
    });

    test('もうすぐ成長（80% から）：いつも先頭に「もうすぐ」。79% までは今までどおり', () {
      for (final (stage, energy, text) in [
        (GrowthStage.egg, 799, null),
        (GrowthStage.egg, 800, 'もうすぐ うまれるよ！ あと 200'),
        (GrowthStage.baby, 4199, null),
        (GrowthStage.baby, 4200, 'もうすぐ 成長するよ！ あと 800'),
        (GrowthStage.child, 16999, null),
        (GrowthStage.child, 17000, 'もうすぐ 成長するよ！ あと 3,000'),
        (GrowthStage.adult, 299000, null), // おとなの先は急かさない
      ]) {
        final pet = _pet(stage: stage, energy: energy);
        expect(pet.nearGrowth, text != null, reason: '$stage $energy');
        for (var day = 0; day < 6; day++) {
          final g = pick(points: 48000, pet: pet, day: day);
          expect(g, hasLength(lessThanOrEqualTo(2)));
          if (text != null) expect(g.first.text, text);
          expect(
            g.any((x) => x.text.contains('もうすぐ 成長')),
            stage != GrowthStage.egg && text != null,
          );
        }
      }
      // 選ぶのを待っている間は、進化の案内だけ
      expect(_pet(energy: 20000).nearGrowth, isFalse);
    });

    test('連続記録・秘密の目標では急かさない。使用中のどうぐは案内しない', () {
      final g = pick(
        limit: 9,
        facts: const AchievementFacts(bestStreak: 6),
        items: {'lucky_clover': 1},
        boosts: [
          const ActiveBoost(
            id: 1,
            itemId: 'lucky_clover',
            effect: SpecialEffect.rareBoost,
            total: 3,
            used: 1,
            rate: 10,
            startDate: '2026-12-11',
          ),
        ],
      );
      expect(g.map((x) => x.id), isNot(contains('achievement')));
      expect(g.map((x) => x.id), isNot(contains('item')));
      final near = pick(
        limit: 9,
        facts: AchievementFacts(
          discoveries: {
            for (final m in IslandCatalog.materials.take(8)) 'material:${m.id}',
          },
        ),
      );
      expect(
        near.firstWhere((x) => x.id == 'achievement').text,
        contains('あつめ上手'),
      );
    });

    test('たまご・なかよし度最大・進化待ちでは、その案内を出さない', () {
      final egg = pick(
        pet: _pet(stage: GrowthStage.egg, energy: 100),
        limit: 9,
      );
      expect(egg.map((x) => x.id), isNot(contains('bond')));
      expect(egg.firstWhere((x) => x.id == 'growth').text, contains('うまれる'));
      final best = pick(pet: _pet(affinity: 100), limit: 9);
      expect(best.map((x) => x.id), isNot(contains('bond')));
      final waiting = pick(pet: _pet(energy: 130000), limit: 9);
      expect(waiting.map((x) => x.id), isNot(contains('growth')));
    });
  });

  test('ひとりごと：もうすぐの楽しみ。データがなければ言わない・エリア名は出ない', () {
    IdleContext ctx({bool near = false, String? snack, bool best = false}) =>
        IdleContext(
          personality: Personality.friendly,
          closeness: Closeness.bestFriend,
          time: IdleTime.day,
          nearArea: near,
          nearGrowth: near,
          snack: snack,
          bestPartner: best,
        );
    expect(IdleTalk.topics(ctx()), isNot(contains(IdleTopic.upcoming)));
    final lines = IdleTalk.lines(
      ctx(near: true, snack: 'ちいさなきのみ'),
      IdleTopic.upcoming,
    );
    expect(lines, contains('もう少し歩いたら、新しい場所に行けるかも！'));
    expect(lines, contains('もうすぐ大きくなれそう！'));
    expect(lines, contains('この前見つけたちいさなきのみ、一緒に食べない？'));
    for (final a in IslandCatalog.areas) {
      expect(lines.where((l) => l.contains(a.name)), isEmpty);
    }
    expect(
      IdleTalk.lines(ctx(best: true), IdleTopic.hearts),
      contains('きみと一緒にお散歩するのが大好き！'),
    );
    expect(
      IdleTalk.lines(ctx(), IdleTopic.hearts),
      isNot(contains('きみと一緒にお散歩するのが大好き！')),
    );
  });

  group('画面', () {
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
      Widget? home,
      Size size = const Size(390, 844),
      double scale = 1,
      Future<void> Function()? before,
    }) async {
      mockAdsPlatformChannel();
      final clock = FakeClock(DateTime(2026, 12, 11, 12))..install();
      addTearDown(clock.uninstall);
      await t.binding.setSurfaceSize(size);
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
        await store().markAchievementsSeen();
        await before?.call();
      });
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            builder: (c, w) => MediaQuery(
              data: MediaQuery.of(
                c,
              ).copyWith(textScaler: TextScaler.linear(scale)),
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

    final notice = find.byKey(const Key('find-notice'));
    int goalCount() => find
        .byWidgetPredicate(
          (w) => switch (w.key) {
            ValueKey<String>(:final value) => value.startsWith('next-goal-'),
            _ => false,
          },
        )
        .evaluate()
        .length;

    testWidgets('発見のお知らせ：出る → 閉じても受け取れる → もう出ない', (t) async {
      await open(t);
      expect(notice, findsNothing);
      await t.runAsync(() => store().debugExploreDays(1, 2000, always: true));
      await t.pump();
      expect(notice, findsNothing, reason: '少し待ってから');
      await t.pump(const Duration(milliseconds: 950));
      await settle(t, 6);
      expect(notice, findsOneWidget);
      expect(t.getSize(notice).height, lessThan(200), reason: '画面をおおわない');
      expect(find.textContaining('NEW'), findsWidgets);
      await t.tap(find.byKey(const Key('find-notice-close')));
      await settle(t, 8);
      expect(notice, findsNothing);
      expect(store().snapshot.islandFinds.single.notified, isTrue);
      expect(store().snapshot.islandFinds.single.claimable, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(notice, findsNothing);
      await close(t);
    });

    for (final (i, tab) in const ['しま', 'もちもの', '図鑑', 'きろく'].indexed) {
      testWidgets('ホーム以外でも出る：$tab。アプリを開き直しても、もう出ない', (t) async {
        await open(t);
        await t.tap(find.text(tab).last);
        await settle(t, 4);
        await t.runAsync(() => store().debugExploreDays(1, 2000, always: true));
        await t.pump();
        await t.pump(const Duration(milliseconds: 950));
        await settle(t, 4);
        expect(notice, findsOneWidget);
        expect(
          t.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
          i + 1,
        );
        // 下の画面はそのまま操作できる
        await t.tap(find.text('ホーム').last);
        await settle(t, 2);
        expect(
          t.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
          0,
        );
        expect(t.takeException(), isNull);
        // 画面を作り直す（起動しなおしたときと同じ）→ 出ない・受け取りは残る
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
        await t.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              home: GameHomeShell(
                adsReady: false,
                onWatchRewarded: () async {},
                onShowSouvenirs: () async {},
                onRequestPermission: () async {},
              ),
            ),
          ),
        );
        await t.pump(const Duration(seconds: 2));
        await settle(t, 4);
        expect(notice, findsNothing);
        expect(store().snapshot.islandFinds.single.claimable, isTrue);
        await close(t);
      });
    }

    testWidgets('別の画面を開いているあいだは待つ。そこで受け取ったら、もう知らせない', (t) async {
      await open(t);
      final nav = Navigator.of(t.element(find.byType(GameHomeShell)));
      nav.push(
        MaterialPageRoute<void>(builder: (_) => const IslandEventsScreen()),
      );
      await settle(t, 8);
      await t.runAsync(() => store().debugExploreDays(1, 2000, always: true));
      await settle(t, 4);
      await t.pump(const Duration(seconds: 3));
      expect(notice, findsNothing);
      await t.runAsync(() => store().claimIslandFinds());
      await settle(t, 4);
      nav.pop();
      await settle(t, 8);
      await t.pump(const Duration(seconds: 2));
      expect(notice, findsNothing);
      await close(t);
    });

    testWidgets('進化の演出が先。終わってからお知らせが出る', (t) async {
      await open(t);
      await t.runAsync(() async {
        await store().debugSetGrowth(GrowthStage.baby, null);
        await store().debugAddEnergy(30000);
        await store().debugExploreDays(1, 2000, always: true);
      });
      for (var i = 0; i < 40 && !evolutionShowing.value; i++) {
        await settle(t, 1);
      }
      expect(evolutionShowing.value, isTrue);
      await t.pump(const Duration(seconds: 2));
      expect(notice, findsNothing);
      for (var i = 0; i < 20 && evolutionShowing.value; i++) {
        await t.tapAt(const Offset(195, 700));
        await settle(t, 4);
      }
      expect(evolutionShowing.value, isFalse);
      await t.pump(const Duration(milliseconds: 950));
      await settle(t, 6);
      expect(notice, findsOneWidget);
      await close(t);
    });

    testWidgets('しばらくすると自分で消える。「おみやげを見る」で島のできごとへ', (t) async {
      await open(t);
      await t.runAsync(() => store().debugExploreDays(1, 2000, always: true));
      await t.pump();
      await t.pump(const Duration(milliseconds: 950));
      await settle(t, 4);
      expect(notice, findsOneWidget);
      await t.tap(find.byKey(const Key('find-notice-open')));
      await settle(t, 12);
      expect(find.byType(IslandEventsScreen), findsOneWidget);
      expect(find.byKey(const Key('island-claim')), findsOneWidget);
      await close(t);
    });

    testWidgets('広告の表示中・ダイアログの間は待ち、終わってから出す', (t) async {
      await open(t);
      final gate = c.read(fullScreenAdGateProvider);
      gate.tryAcquire();
      await t.runAsync(() => store().debugExploreDays(1, 2000, always: true));
      await t.pump();
      await t.pump(const Duration(seconds: 5));
      expect(notice, findsNothing);
      // 広告が終わったと同時にダイアログ
      final context = t.element(find.byType(GameHomeShell));
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('操作中')),
      );
      await t.pump(const Duration(milliseconds: 300));
      gate.release();
      await t.pump(const Duration(seconds: 3));
      expect(notice, findsNothing);
      Navigator.of(context).pop();
      await settle(t, 6);
      await t.pump(const Duration(milliseconds: 950));
      await settle(t, 4);
      expect(notice, findsOneWidget);
      await close(t);
    });

    testWidgets('新しいエリア：島のタブへ案内。島の演出を見たら、もう知らせない', (t) async {
      await open(t);
      await t.runAsync(() => store().debugUnlockArea('forest'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 950));
      await settle(t, 4);
      expect(notice, findsOneWidget);
      expect(
        find.descendant(of: notice, matching: find.textContaining('きのこの森')),
        findsNothing,
      );
      await t.tap(find.byKey(const Key('find-notice-area')));
      await settle(t, 6);
      expect(
        t.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );
      expect(store().snapshot.island.unannounced, isEmpty);
      await close(t);
    });

    testWidgets('最高の相棒：ホームで 1 回だけ演出し、閉じたら印が付く', (t) async {
      await open(t, before: () => store().debugSetAffinity(100));
      await settle(t, 6);
      expect(find.byKey(const Key('bond-max')), findsOneWidget);
      expect(find.textContaining('「最高の相棒」に なった'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      await t.tap(find.byKey(const Key('bond-max')));
      await settle(t, 12);
      expect(find.byKey(const Key('bond-max')), findsNothing);
      expect(store().snapshot.growth.bondMax, 2);
      await close(t);
    });

    // (画面, 文字の大きさ, お楽しみの件数, ペットの大きさの下限)
    for (final (size, scale, goals, pet) in const [
      (Size(320, 568), 1.0, 1, 95),
      (Size(375, 607), 1.0, 1, 125), // iPhone SE からバナーの分を引いた高さ
      (Size(375, 530), 1.0, 0, 70),
      (Size(360, 640), 1.3, 0, 120),
      (Size(390, 844), 2.0, 0, 90),
      (Size(390, 844), 1.0, 2, 200),
    ]) {
      testWidgets('ホーム ${size.width.toInt()}×${size.height.toInt()} 文字 $scale：'
          'お楽しみ・お知らせを出してもはみ出さない', (t) async {
        await open(
          t,
          size: size,
          scale: scale,
          before: () async {
            await store().debugAddSpecialItem('boost_shoes', 1);
            await store().debugExploreDays(2, 10000, always: true);
          },
        );
        await t.pump(const Duration(milliseconds: 950));
        await settle(t, 4);
        expect(t.takeException(), isNull);
        expect(notice, findsOneWidget);
        expect(goalCount(), goals, reason: '狭いほど件数を減らす');
        expect(
          t.widget<LivelyPet>(find.byType(LivelyPet)).size,
          greaterThanOrEqualTo(pet),
          reason: 'ペットの場所を先に残す',
        );
        expect(
          t.getRect(find.text('ごはん')).bottom,
          lessThanOrEqualTo(size.height),
        );
        await close(t);
      });
    }

    testWidgets('図鑑：見つけた素材だけ開ける → くわしい説明 → もちものの「島の素材」へ', (t) async {
      await open(
        t,
        before: () async {
          await store().debugAddIslandItem('hane', 2);
          await store().useIslandItem('hane', store().snapshot.growth.id);
        },
      );
      await t.tap(find.text('図鑑'));
      await settle(t, 4);
      // 素材は 2 つめのタブ（Ver.2.1）
      await t.tap(find.byKey(const Key('zukan-tab-items')));
      await settle(t, 8);
      final cell = find.byKey(const Key('zukan-hane'));
      await t.scrollUntilVisible(
        cell,
        200,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      // まだの素材は名前も絵も出さず、開けない
      expect(find.text('よつばのクローバー'), findsNothing);
      expect(
        t
            .widget<InkWell>(
              find.descendant(
                of: find.byKey(const Key('zukan-clover4')),
                matching: find.byType(InkWell),
              ),
            )
            .onTap,
        isNull,
      );
      await t.tap(cell);
      await settle(t, 6);
      expect(find.byKey(const Key('material-detail')), findsOneWidget);
      for (final s in ['使い道', '使うと', '手に入れ方', '使える画面', '1こ', 'わかっている好み']) {
        expect(find.text(s), findsOneWidget, reason: s);
      }
      expect(find.textContaining('さんぽどり：💖大好き'), findsOneWidget);
      await t.tap(find.byKey(const Key('detail-open-inventory')));
      await settle(t, 12);
      expect(find.byKey(const Key('island-item-hane')), findsOneWidget);
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('プロフィール：わかった好みだけ・いまのボーナス', (t) async {
      await open(
        t,
        home: const ProfileScreen(speciesId: 'sanpodori', petId: 'x'),
        before: () async {
          await store().debugAddIslandItem('hane', 1);
          await store().useIslandItem('hane', store().snapshot.growth.id);
          await store().debugSetAffinity(60);
        },
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: ProfileScreen(
              speciesId: 'sanpodori',
              petId: store().snapshot.growth.id,
            ),
          ),
        ),
      );
      await settle(t, 4);
      expect(find.textContaining('×1.3'), findsOneWidget);
      expect(find.textContaining('「最高の相棒」まで あと 40'), findsOneWidget);
      await t.scrollUntilVisible(
        find.byKey(const Key('profile-gifts')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('大好き：🪶ふわふわの羽'), findsOneWidget);
      expect(find.textContaining('よつばのクローバー'), findsNothing);
      await close(t);
    });
  });
}
