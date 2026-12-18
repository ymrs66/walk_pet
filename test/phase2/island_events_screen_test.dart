// Phase 3-2〜3-4 の画面：島のできごと（受け取り）・島の素材・素材の図鑑・住人とのふれあい。
// 付与が二重にならないことは island_explore_test（SQLite）で確かめる。ここは表示と操作の流れ。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/models/daily_reward_state.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/models/streak_state.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/domain/pets/gift_taste.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/personality.dart';
import 'package:walk_pet/domain/pets/sleep.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/island/island_events_screen.dart';
import 'package:walk_pet/presentation/screens/island/island_items.dart';
import 'package:walk_pet/presentation/screens/island/island_screen.dart';

import '../helpers/fake_clock.dart';
import '../helpers/test_harness.dart';

/// 受け取り・使う・なでるの呼び出しだけを記録するストア
class _FakeStore extends GameStore {
  int claims = 0;
  final used = <(String, String)>[];
  final touched = <String>[];
  final claimGate = <Future<void>>[];

  @override
  GameSnapshot get snapshot => const GameSnapshot(
    pet: Pet.defaultPet,
    lastFedAt: null,
    inventory: [],
    rewardState: DailyRewardState(date: '2026-12-11'),
    streak: StreakState(),
    totalSteps: 0,
    adRewardsToday: 0,
    revision: 0,
  );

  @override
  Future<IslandClaim> claimIslandFinds() async {
    claims++;
    if (claimGate.isNotEmpty) await claimGate.removeAt(0);
    return const IslandClaim(
      items: {'kinomi_s': 2, 'clover4': 1},
      newMaterials: ['clover4'],
    );
  }

  @override
  Future<IslandUseResult?> useIslandItem(String itemId, String petId) async {
    used.add((itemId, petId));
    return IslandCatalog.material(itemId).use == MaterialUse.gift
        ? const IslandUseResult(
            gained: 4,
            taste: GiftTaste.love,
            firstTime: true,
          )
        : const IslandUseResult(gained: 2);
  }

  @override
  Future<bool> touchResident(String petId) async {
    touched.add(petId);
    return true;
  }

  // Phase 4e：住人のシートは pat を使う（性格・機嫌はホームと共通）
  @override
  Future<PatOutcome?> pat(
    String? petId, {
    Personality? personality,
    bool shownAsleep = false,
    DateTime? clock,
    PetRest? rest,
  }) async {
    touched.add(petId!);
    return const PatOutcome(
      reaction: PatReaction.happy,
      personality: Personality.friendly,
      closeness: Closeness.warming,
      streak: 1,
      gained: true,
      line: 'えへへ',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  // 住人は昼（12〜17 時）にお昼寝することがある。流す時刻で結果が変わらないよう、朝に固定する
  late FakeClock clock;
  setUp(() => clock = FakeClock(DateTime(2026, 12, 11, 10))..install());
  tearDown(() => clock.uninstall());

  const partner = PetGrowth(
    id: 'a',
    speciesId: 'sanpodori',
    name: 'ぴよすけ',
    stage: GrowthStage.adult,
    branch: 'genki',
    energy: 120000,
    affinity: 3,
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
  IslandFindRecord rec(
    String date,
    int slot, {
    bool claimed = false,
    IslandEventKind? kind,
    bool ability = false,
    String material = 'kinomi_s',
  }) => IslandFindRecord(
    date: date,
    slot: slot,
    areaId: 'meadow',
    petId: 'a',
    petName: 'ぴよすけ',
    speciesId: 'sanpodori',
    materialId: material,
    count: 1,
    story: 'ぴよすけははじまりの草原へ。#$date-$slot',
    claimed: claimed,
    mateName: kind == null ? null : 'しめじろう',
    eventKind: kind,
    abilityUsed: ability,
  );

  late _FakeStore store;

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    List<IslandFindRecord> finds = const [],
    Map<String, int> items = const {},
    Size size = const Size(390, 720),
  }) async {
    store = _FakeStore();
    final prefs = await preparePrefs({'onboarding_completed': true});
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          gameStoreProvider.overrideWithValue(store),
          islandProvider.overrideWithValue(
            const IslandState(unlocked: {'meadow', 'forest'}),
          ),
          petsProvider.overrideWithValue(const [partner, resident]),
          islandFindsProvider.overrideWithValue(finds),
          islandItemsProvider.overrideWithValue(items),
        ],
        child: MaterialApp(home: Scaffold(body: home)),
      ),
    );
    await tester.pump();
  }

  testWidgets('できごと：日ごとにまとめ、だれ・どこ・何・得意・交流が分かる', (tester) async {
    await pump(
      tester,
      const IslandEventsScreen(),
      finds: [
        rec('2026-12-11', 0, kind: IslandEventKind.nakayoshi),
        rec('2026-12-11', 1, ability: true, material: 'clover4'),
        rec('2026-12-10', 0, claimed: true, kind: IslandEventKind.dekoboko),
      ],
    );
    expect(find.text('12月11日'), findsOneWidget);
    expect(find.text('12月10日'), findsOneWidget);
    expect(find.text('受け取りずみ'), findsOneWidget);
    expect(find.textContaining('#2026-12-11-0'), findsOneWidget);
    expect(find.text('なかよし'), findsOneWidget);
    expect(find.text('でこぼこ'), findsOneWidget);
    expect(find.text('とくい'), findsOneWidget);
    expect(find.text('めずらしい'), findsOneWidget);
    expect(find.textContaining('🍀 よつばのクローバー ×1'), findsOneWidget);
    expect(find.textContaining('まとめて受け取る（2件・2こ）'), findsOneWidget);
  });

  testWidgets('受け取り：表示中は全画面広告を止める。連打しても 1 回だけ呼ぶ', (tester) async {
    await pump(
      tester,
      const IslandEventsScreen(),
      finds: [rec('2026-12-11', 0)],
    );
    final gate = Completer<void>();
    store.claimGate.add(gate.future);
    await tester.tap(find.byKey(const Key('island-claim')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('island-claim')));
    await tester.pump();
    expect(store.claims, 1, reason: '受け取り中はボタンを押せない');
    expect(islandRewardShowing.value, isTrue);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('島のおみやげを受け取った！'), findsOneWidget);
    expect(find.text('NEW'), findsOneWidget);
    expect(find.text('新しい素材を図鑑に登録しました'), findsOneWidget);
    expect(islandRewardShowing.value, isTrue, reason: '報酬の表示中');
    await tester.tap(find.text('とじる'));
    await tester.pumpAndSettle();
    expect(islandRewardShowing.value, isFalse);
  });

  testWidgets('できごとがないときは、探索のしくみを案内する', (tester) async {
    await pump(tester, const IslandEventsScreen());
    expect(find.textContaining('2,000歩ごとに'), findsOneWidget);
    expect(find.byKey(const Key('island-claim')), findsNothing);
  });

  testWidgets('島の素材：たべもの・おくりもの・コレクションを分け、おくる相手を選べる', (tester) async {
    await pump(
      tester,
      const IslandItemsView(),
      items: {'kinomi_s': 2, 'happa': 1, 'tane': 3},
    );
    expect(find.text('たべもの'), findsOneWidget);
    expect(find.text('おくりもの'), findsOneWidget);
    expect(find.text('コレクション'), findsOneWidget);
    expect(find.textContaining('ちいさなきのみ  ×2'), findsOneWidget);
    expect(find.text('食べる'), findsOneWidget);
    expect(find.text('おくる'), findsOneWidget);
    await tester.tap(find.text('食べる'));
    await tester.pumpAndSettle();
    expect(store.used.last, ('kinomi_s', 'a'), reason: 'たべものはパートナーと');
    // お知らせ（スナックバー）が消えてから
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.tap(find.text('おくる'));
    await tester.pumpAndSettle();
    expect(find.textContaining('好みは まだ わからない'), findsWidgets);
    await tester.tap(find.text('しめじろう'));
    await tester.pumpAndSettle();
    expect(store.used.last, ('happa', 'b'));
    // 好みに合わせた反応（Phase 6-3b）
    expect(find.byKey(const Key('gift-reaction')), findsOneWidget);
    expect(find.textContaining('「大好き」'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('島の住人：タップでおしゃべり・なでる', (tester) async {
    await pump(tester, const IslandScreen(active: true), items: {'happa': 1});
    await tester.tap(find.byKey(const Key('resident-b')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('しめじろう'), findsWidgets);
    expect(find.textContaining('とくい：もりのはかせ'), findsOneWidget);
    expect(
      find.textContaining('道のことで言い合い'),
      findsOneWidget,
      reason: 'でこぼこの相手のひとこと',
    );
    await tester.tap(find.byKey(const Key('resident-pet')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.touched, ['b']);
    expect(find.textContaining('なかよし +1'), findsOneWidget);
  });

  testWidgets('島の画面：受け取れるおみやげがあれば知らせる（小さい画面でもはみ出さない）', (tester) async {
    await pump(
      tester,
      const IslandScreen(active: true),
      finds: [rec('2026-12-11', 0), rec('2026-12-11', 1)],
      size: const Size(320, 520),
    );
    expect(find.text('おみやげ 2件 受け取れます'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
