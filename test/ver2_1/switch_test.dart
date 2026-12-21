// Ver.2.1 Step 3：ホームでの切り替え（報告書 165 §2・§8、報告書 168）。
//
// - 1 匹なら、いままでの画面（ミニアイコン・スワイプ・おさんぽボタンなし）
// - ミニアイコンは迎えた順で固定。見ている子に緑の輪、おさんぽ相棒に👣、待っている子に「！」
// - スワイプ・アイコンで見る子だけが替わる。おさんぽ相棒・歩数の行き先は変わらない
// - 画面の端からのスワイプ・短いスワイプでは替わらない。端の子からは反対の端へ回る（Ver.2.1）
// - なでる・ごはんは見ている子に。「この子とおさんぽする」で相棒が替わる
// - 2 匹目の説明は一度だけ。ⓘ・なかま・ヘルプから見なおせる
// - 島で自由に暮らす子は、切り替えに入らない
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/data/models/health_permission_status.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/help/help_topics.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/hint_provider.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/screens/game/pets_screen.dart';
import 'package:walk_pet/presentation/providers/tab_request.dart';
import 'package:walk_pet/domain/island/island.dart';
import 'package:walk_pet/presentation/widgets/pet2/home_stage.dart';
import 'package:walk_pet/presentation/widgets/pet2/lively_pet.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import '../phase4/audio_service_test.dart' show FakeAudioBackend;

void main() {
  late ProviderContainer c;
  late FakeClock clock;
  late FakeHealthRepository health;
  DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;
  PetGrowth pet(String id) =>
      store().snapshot.pets.firstWhere((p) => p.id == id);
  String viewed() => c.read(homePetProvider).id;
  String partner() => store().snapshot.growth.id;

  Future<void> settle(WidgetTester t, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  var gen = 0;
  Widget shell({bool still = false, double text = 1}) =>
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
          home: GameHomeShell(
            key: ValueKey(gen),
            adsReady: false,
            onWatchRewarded: () async {},
            onShowSouvenirs: () async {},
            onRequestPermission: () async {},
          ),
        ),
      );

  /// 育てている子を足す（[created] で迎えた順を決める）。島の子にするなら [free]
  Future<String> addPet(
    String speciesId, {
    required String created,
    GrowthStage stage = GrowthStage.adult,
    bool free = false,
    bool branchReady = false,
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
    final s = branchReady ? GrowthStage.child : stage;
    await db.update(
      'pets',
      {
        'growth_stage': s.name,
        'stage_seen': s.name,
        'branch': s.index >= GrowthStage.adult.index ? row['branch'] : null,
        'energy': branchReady
            ? cfg.threshold(GrowthStage.adult)
            : cfg.threshold(s),
        'created_at': created,
        'free_since': free ? '2026-12-10T00:00:00.000' : null,
      },
      where: 'id = ?',
      whereArgs: [row['id']],
    );
    await store().debugCalmPet(null); // 画面へ知らせる
    return row['id'] as String;
  }

  /// [pets]：育てている子の数（パートナーをふくむ）。説明はまだ見ていない（[introSeen] なら見た）
  Future<List<String>> open(
    WidgetTester t, {
    int pets = 2,
    bool introSeen = true,
    bool still = false,
    double text = 1,
    Size size = const Size(390, 844),
    Future<void> Function()? before,
  }) async {
    mockAdsPlatformChannel();
    clock = FakeClock(DateTime(2026, 12, 21, 12))..install();
    addTearDown(clock.uninstall);
    health = FakeHealthRepository(steps: 0);
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    final ids = <String>[];
    await t.runAsync(() async {
      c = await createDbContainer(
        prefs: await preparePrefs({
          'onboarding_completed': true,
          'intro_shown': true,
          if (introSeen) 'hints_seen': ['partner'],
        }),
        health: health,
        locations: await tempLocations(),
        overrides: [audioBackendProvider.overrideWithValue(FakeAudioBackend())],
      );
      await store().debugSetGrowth(GrowthStage.adult, 'genki');
      // パートナーは 12/5 に迎えた（ほかの子の前後に並ぶように）
      await store().db.rawDatabase.update('pets', {
        'created_at': '2026-12-05T00:00:00.000',
      }, where: 'is_partner = 1');
      ids.add(partner());
      const species = ['ashipo', 'arukinoko', 'ashipo', 'arukinoko', 'ashipo'];
      for (var i = 1; i < pets; i++) {
        // 1 匹目（12/01）はパートナーより先、ほかは後に迎えた
        ids.add(
          await addPet(
            species[i - 1],
            created: i == 1
                ? '2026-12-01T00:00:00.000'
                : '2026-12-1${i}T00:00:00.000',
          ),
        );
      }
      await before?.call();
      await store().markAchievementsSeen();
    });
    await t.pumpWidget(shell(still: still, text: text));
    await settle(t, 4);
    return ids;
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
    await t.runAsync(() => closeDbContainer(c));
  }

  final switcher = find.byKey(const Key('pet-switcher'));
  final ok = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.text('わかった'),
  );
  Finder icon(String id) => find.byKey(Key('pet-icon-$id'));
  Rect stage(WidgetTester t) => t.getRect(find.byKey(const Key('home-swipe')));

  /// 舞台の上で横にはらう（[from]：左端からの位置。null なら真ん中）
  Future<void> swipe(WidgetTester t, double dx, {double? from}) async {
    final r = stage(t);
    final start = Offset(from ?? r.center.dx, r.center.dy);
    await t.dragFrom(start, Offset(dx, 0));
    await t.pump(const Duration(milliseconds: 300));
    await settle(t, 2);
  }

  /// 説明を閉じる（閉じる動きが終わるまで、数コマ進める）
  Future<void> closeDialog(WidgetTester t) async {
    await t.tap(ok);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  /// 迎えた順の並び（ミニアイコンの左から）
  List<String> order(WidgetTester t, List<String> ids) => [
    ...ids,
  ]..sort((a, b) => t.getCenter(icon(a)).dx.compareTo(t.getCenter(icon(b)).dx));

  testWidgets('1 匹：いままでの画面（アイコン・スワイプ・おさんぽボタンなし。説明も出ない）', (t) async {
    await open(t, pets: 1, introSeen: false);
    expect(switcher, findsNothing);
    expect(find.byKey(const Key('home-swipe')), findsNothing);
    expect(find.byKey(const Key('home-walk-with')), findsNothing);
    expect(find.byKey(const Key('home-walking')), findsNothing);
    expect(find.text(HelpTopics.partner.title), findsNothing);
    await close(t);
  });

  testWidgets('2 匹目の説明：一度だけ出る。開きなおしても出ない。ⓘ・なかまから見なおせる', (t) async {
    await open(t, introSeen: false);
    await t.pump(const Duration(seconds: 1));
    await settle(t, 2);
    expect(find.text(HelpTopics.partner.title), findsOneWidget);
    // はじめは短い 4 点（Ver.2.1 追加調整）。くわしい説明は ⓘ・ヘルプ
    for (final p in HelpTopics.partnerIntro.points) {
      expect(find.text('・$p'), findsOneWidget);
    }
    expect(HelpTopics.partnerIntro.points, hasLength(4));
    expect(find.textContaining('歩いた歩数で育つのは'), findsOneWidget);
    expect(find.textContaining('スワイプや 上のアイコン'), findsOneWidget);
    expect(find.textContaining('ごはんをあげたり なでたり'), findsOneWidget);
    expect(find.textContaining('「この子とおさんぽする」で'), findsOneWidget);
    expect(find.text(HelpTopics.partnerIntroFooter), findsOneWidget);
    expect(find.text('・${HelpTopics.partner.points.last}'), findsNothing);
    expect(c.read(hintsProvider), contains('partner'), reason: '出す前に保存');
    await closeDialog(t);
    expect(find.text(HelpTopics.partner.title), findsNothing);
    // 開きなおしても出ない
    gen++;
    await t.pumpWidget(shell());
    await settle(t, 6);
    await t.pump(const Duration(seconds: 2));
    expect(find.text(HelpTopics.partner.title), findsNothing);
    // ⓘ から見なおせる（こちらは くわしい 5 点）
    await t.tap(find.byKey(const Key('pet-switcher-info')));
    await settle(t, 2);
    expect(find.text(HelpTopics.partner.title), findsOneWidget);
    for (final p in HelpTopics.partner.points) {
      expect(find.text('・$p'), findsOneWidget);
    }
    await closeDialog(t);
    expect(find.text(HelpTopics.partner.title), findsNothing);
    // ヘルプの一覧にも入っている
    expect(
      HelpTopics.all(isIOS: false).map((h) => h.id),
      contains(HelpTopics.partner.id),
    );
    await close(t);
  });

  testWidgets('アイコン：迎えた順で固定。輪・👣・読み上げ。相棒を替えても並びは同じ', (t) async {
    final ids = await open(t, pets: 3);
    // ids[1]（12/01）→ パートナー（12/05）→ ids[2]（12/12）
    expect(order(t, ids), [ids[1], ids[0], ids[2]]);
    expect(find.byKey(Key('pet-icon-partner-${ids[0]}')), findsOneWidget);
    expect(find.byKey(Key('pet-icon-partner-${ids[1]}')), findsNothing);
    expect(
      t.getSemantics(icon(ids[0])),
      matchesSemantics(
        label: '${pet(ids[0]).name}、おさんぽ相棒、表示中',
        isButton: true,
        isSelected: true,
        hasSelectedState: true,
        hasTapAction: true,
      ),
    );
    await t.tap(icon(ids[2]));
    await settle(t, 4);
    expect(viewed(), ids[2]);
    expect(partner(), ids[0], reason: '見るだけでは、おさんぽ相棒は替わらない');
    expect(find.byKey(const Key('home-walk-with')), findsOneWidget);
    // おさんぽ相棒を替える：まず確認。キャンセルなら替わらない
    await t.tap(find.byKey(const Key('home-walk-with')));
    await settle(t, 2);
    expect(find.text('${pet(ids[2]).name}とおさんぽする？'), findsOneWidget);
    expect(
      find.text('これから歩いた歩数は、${pet(ids[2]).name}の成長に使われるよ。'),
      findsOneWidget,
    );
    await t.tap(find.byKey(const Key('walk-with-cancel')));
    await settle(t, 4);
    expect(find.byKey(const Key('walk-with-ask')), findsNothing);
    expect(partner(), ids[0], reason: 'キャンセルでは替わらない');
    expect(viewed(), ids[2]);
    // もう一度押して「おさんぽする」
    await t.tap(find.byKey(const Key('home-walk-with')));
    await settle(t, 2);
    await t.tap(find.byKey(const Key('walk-with-ok')));
    await settle(t, 8);
    expect(partner(), ids[2]);
    expect(viewed(), ids[2]);
    expect(find.text('${pet(ids[2]).name}とおさんぽすることになったよ！'), findsOneWidget);
    expect(find.byKey(const Key('home-walking')), findsOneWidget);
    expect(find.byKey(Key('pet-icon-partner-${ids[2]}')), findsOneWidget);
    expect(order(t, ids), [ids[1], ids[0], ids[2]], reason: '並びは動かない');
    await close(t);
  });

  testWidgets('スワイプ：左で次・右で前。端からは反対の端へ回る。短い・画面の端からは替わらない', (t) async {
    final ids = await open(t, pets: 3);
    final list = [ids[1], ids[0], ids[2]]; // 迎えた順
    expect(viewed(), ids[0]);
    await swipe(t, -160);
    expect(viewed(), list[2], reason: '左へ：次の子');
    await swipe(t, -160);
    expect(viewed(), list[0], reason: '最後の子の次は、最初の子');
    await swipe(t, 160);
    expect(viewed(), list[2], reason: '最初の子の前は、最後の子');
    await swipe(t, 160);
    await swipe(t, 160);
    expect(viewed(), list[0], reason: '右へ：前の子');
    await swipe(t, 30);
    await swipe(t, -30);
    expect(viewed(), list[0], reason: '短いと元に戻る');
    await swipe(t, -160, from: 10);
    expect(viewed(), list[0], reason: '左端 24dp は OS の「戻る」に残す');
    expect(partner(), ids[0]);
    await close(t);
  });

  testWidgets('ループ：2 匹なら左右どちらでも替わる。アイコンの選択と相棒は合っている', (t) async {
    final ids = await open(t, pets: 2);
    final list = [ids[1], ids[0]]; // 迎えた順
    bool selected(String id) => t.getSemantics(icon(id)).label.contains('表示中');
    for (final dx in [-160.0, -160.0, 160.0, 160.0]) {
      final before = viewed();
      await swipe(t, dx);
      expect(viewed(), isNot(before), reason: '向き $dx でも替わる');
      for (final id in list) {
        expect(selected(id), id == viewed(), reason: 'アイコンの選択が表示と同じ');
      }
      expect(partner(), ids[0], reason: '見るだけでは相棒は替わらない');
    }
    // 右端 24dp も OS に残す
    final before = viewed();
    final w = t.view.physicalSize.width / t.view.devicePixelRatio;
    await swipe(t, -160, from: w - 10);
    expect(viewed(), before);
    await close(t);
  });

  testWidgets('ループ：1 匹ならスワイプの場所がなく、替わらない', (t) async {
    final ids = await open(t, pets: 1);
    expect(find.byKey(const Key('home-swipe')), findsNothing);
    expect(viewed(), ids[0]);
    await close(t);
  });

  testWidgets('ループ：続けてはらっても、表示・アイコン・ずれが合う', (t) async {
    final ids = await open(t, pets: 3);
    final list = [ids[1], ids[0], ids[2]];
    // 動きが終わる前に、続けて 7 回はらう（3 匹で 1 周＋1 つ進む）
    final r = t.getRect(find.byKey(const Key('home-swipe')));
    for (var i = 0; i < 7; i++) {
      await t.dragFrom(r.center, const Offset(-160, 0));
      await t.pump(const Duration(milliseconds: 40));
    }
    await settle(t, 4);
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    final i0 = list.indexOf(ids[0]);
    expect(viewed(), list[(i0 + 7) % 3]);
    expect(find.byKey(Key('pet-icon-${viewed()}')), findsOneWidget);
    expect(t.getSemantics(icon(viewed())).label, contains('表示中'));
    // ずれが残っていない：ゆっくり 1 周して同じ子に戻ったときと、同じ位置にいる
    final id = viewed();
    final fast = t.getRect(find.byKey(ValueKey(id)).first);
    for (var i = 0; i < 3; i++) {
      await swipe(t, -160);
    }
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(viewed(), id);
    expect(t.getRect(find.byKey(ValueKey(id)).first), fast);
    expect(partner(), ids[0]);
    await close(t);
  });

  testWidgets('なでる：見ている子だけ。軽いタップはスワイプにならない', (t) async {
    final ids = await open(t);
    await t.tap(icon(ids[1]));
    // おひるね中だと、なでても起こすだけ（回数に入らない）。起こしておく
    await t.runAsync(() => store().wakePet(ids[1]));
    await settle(t, 4);
    final p0 = pet(ids[0]).touchesToday, p1 = pet(ids[1]).touchesToday;
    // 舞台の主役（見ている子）。遊びに来た子の体ではない
    await t.tap(
      find
          .descendant(
            of: find.byKey(ValueKey(ids[1])),
            matching: find.byKey(const Key('pet-body')),
          )
          .first,
    );
    // 保存が終わるまで待つ
    for (var i = 0; i < 20 && pet(ids[1]).touchesToday == p1; i++) {
      await settle(t, 1);
    }
    expect(viewed(), ids[1], reason: 'タップでは替わらない');
    expect(pet(ids[1]).touchesToday, p1 + 1);
    expect(pet(ids[0]).touchesToday, p0);
    await close(t);
  });

  testWidgets('歩数：何度切り替えても、おさんぽ相棒にだけ・同じ量だけ入る', (t) async {
    final ids = await open(t, pets: 3);
    final e = {for (final id in ids) id: pet(id).energy};
    for (var i = 0; i < 20; i++) {
      await swipe(t, i.isEven ? -160 : 160);
    }
    health.setSuccess(3000);
    await t.runAsync(() => c.read(gameActionsProvider).sync(SyncReason.resume));
    await settle(t, 2);
    expect(pet(ids[0]).energy, greaterThan(e[ids[0]]!));
    expect(pet(ids[1]).energy, e[ids[1]]);
    expect(pet(ids[2]).energy, e[ids[2]]);
    final once = pet(ids[0]).energy;
    await t.runAsync(() => c.read(gameActionsProvider).sync(SyncReason.resume));
    expect(pet(ids[0]).energy, once, reason: '同じ歩数は二重に入らない');
    await close(t);
  });

  testWidgets('BGM は相棒のまま。タブを移っても、見ている子は変わらない', (t) async {
    final ids = await open(t, pets: 3);
    final songs = c.read(mainSongsProvider);
    await t.tap(icon(ids[1]));
    await settle(t, 4);
    expect(viewed(), ids[1]);
    expect(c.read(mainSongsProvider), songs, reason: '見る子を替えても BGM は替えない');
    Finder tab(String label) => find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(label),
    );
    await t.tap(tab('もちもの'));
    await settle(t, 4);
    await t.tap(tab('ホーム'));
    await settle(t, 4);
    expect(viewed(), ids[1], reason: 'タブを移っても、見ている子のまま');
    expect(find.byKey(Key('pet-icon-${ids[1]}')), findsOneWidget);
    expect(partner(), ids[0]);
    await close(t);
  });

  testWidgets('島で自由に暮らす子は、アイコンにもスワイプにも入らない', (t) async {
    late String free;
    await open(
      t,
      before: () async => free = await addPet(
        'arukinoko',
        created: '2026-12-15T00:00:00.000',
        free: true,
      ),
    );
    expect(icon(free), findsNothing);
    expect(
      c.read(switchablePetsProvider).map((p) => p.id),
      isNot(contains(free)),
    );
    // 指しても、おさんぽ相棒を見る
    c.read(viewedPetIdProvider.notifier).state = free;
    await settle(t, 2);
    expect(viewed(), partner());
    await close(t);
  });

  testWidgets('進化を待つ子：アイコンに「！」。帯を押すと、その子に切り替わる（選ぶのはその子の帯から）', (t) async {
    late String ready;
    final ids = await open(
      t,
      before: () async => ready = await addPet(
        'ashipo',
        created: '2026-12-20T00:00:00.000',
        branchReady: true,
      ),
    );
    expect(find.byKey(Key('pet-icon-waiting-$ready')), findsOneWidget);
    expect(find.byKey(Key('pet-icon-waiting-${ids[0]}')), findsNothing);
    await t.pump(const Duration(seconds: 7)); // 強調が終わるまで
    await settle(t, 2);
    await t.tap(find.byKey(const Key('home-call')));
    await settle(t, 6);
    expect(viewed(), ready);
    expect(find.text('進化のときが来たよ！ どちらに育てる？'), findsOneWidget);
    expect(partner(), ids[0]);
    await close(t);
  });

  testWidgets('動きを減らす：その場で替わる（ずれが残らない）', (t) async {
    final ids = await open(t, still: true);
    final before = t.getRect(find.byType(HomeStage));
    await t.tap(icon(ids[1]));
    await t.pump();
    expect(viewed(), ids[1]);
    expect(
      t.getRect(find.byType(HomeStage)).left,
      before.left,
      reason: '横にすべらせない',
    );
    await close(t);
  });

  for (final (w, scale) in [(320.0, 1.0), (360.0, 2.0)]) {
    testWidgets('5 匹・幅 $w・文字 $scale 倍：はみ出さない。押せる範囲は 48dp', (t) async {
      final ids = await open(t, pets: 5, size: Size(w, 800), text: scale);
      expect(t.takeException(), isNull);
      for (final id in ids) {
        final r = t.getRect(icon(id));
        expect(r.width, greaterThanOrEqualTo(48));
        expect(r.height, greaterThanOrEqualTo(48));
        expect(r.right, lessThanOrEqualTo(w + 0.5));
      }
      await close(t);
    });
  }

  testWidgets('もちもの：ごはんの相手は見ている子。名前と顔。どうぐは相棒の名前', (t) async {
    final ids = await open(t);
    await t.runAsync(() async {
      await store().debugAddFood('ninjin');
      await store().debugSetSatiety(0, petId: ids[1]);
    });
    await t.tap(icon(ids[1]));
    await settle(t, 4);
    await t.tap(find.text('もちもの').last);
    await settle(t, 6);
    expect(find.text('${pet(ids[1]).name}に あげる'), findsOneWidget);
    final a0 = pet(ids[0]).affinity, a1 = pet(ids[1]).affinity;
    await t.tap(find.textContaining('に\nあげる').first);
    await settle(t, 10);
    expect(pet(ids[1]).affinity, greaterThan(a1));
    expect(pet(ids[0]).affinity, a0);
    // どうぐのタブ：おさんぽ相棒の名前
    await t.tap(find.text('どうぐ'));
    await settle(t, 6);
    expect(
      find.textContaining('おさんぽ相棒の ${pet(ids[0]).name}に使います'),
      findsOneWidget,
    );
    await close(t);
  });

  testWidgets('ごはん（Ver.2.1）：育つ量・手に入れ方・しまへ。食べると「そだち +N」', (t) async {
    final ids = await open(t);
    await t.runAsync(() async {
      await store().db.rawDatabase.insert('discoveries', {
        'key': IslandCatalog.discoveryKey('kinomi_s'),
        'first_at': '2026-12-01T00:00:00.000',
      });
      await store().debugAddFood('osakana');
      await store().debugSetSatiety(20, petId: ids[1]);
    });
    await t.tap(icon(ids[1])); // あしぽ（おさかな だいすき）
    await settle(t, 4);
    Future<void> openFeed() async {
      await t.tap(find.text('ごはん').first);
      await settle(t, 4);
      await t.pump(const Duration(milliseconds: 400));
    }

    await openFeed();
    expect(find.textContaining('そだち +360'), findsOneWidget);
    expect(
      t.widget<Text>(find.byKey(const Key('feed-growth-note'))).data,
      contains('きょう あと 500'),
    );
    // 手に入れ方：きのみ（だいすきでなくても、並んでいる）
    await t.tap(find.byKey(const Key('food-guide-kinomi')));
    await settle(t, 2);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('food-guide')), findsOneWidget);
    expect(find.textContaining('1,000歩 歩くと'), findsOneWidget);
    expect(find.textContaining('島の「ちいさなきのみ」'), findsWidgets);
    expect(find.textContaining('？の木の実」とは べつの物'), findsOneWidget);
    // しまへ：ごはんの画面も閉じて、島のタブを開く
    await t.tap(find.byKey(const Key('food-guide-island')));
    await settle(t, 4);
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('food-guide')), findsNothing);
    expect(c.read(tabRequestProvider)?.tab, ShellTab.island);
    // ホームへ戻って、あげる
    await t.tap(find.text('ホーム').last);
    await settle(t, 4);
    await t.pump(const Duration(milliseconds: 400));
    final e1 = pet(ids[1]).energy, e0 = pet(ids[0]).energy;
    await openFeed();
    await t.tap(find.textContaining('おさかな ×1'));
    await settle(t, 10);
    expect(pet(ids[1]).energy, e1 + 360);
    expect(pet(ids[0]).energy, e0, reason: '相棒には入らない');
    await t.pump(
      LivelyPetController.eatFor + const Duration(milliseconds: 200),
    );
    expect(find.byKey(const Key('grow-float')), findsOneWidget);
    expect(find.byKey(const Key('grow-pulse')), findsOneWidget);
    await close(t);
  });

  for (final (size, text) in [
    (const Size(320, 568), 1.3),
    (const Size(390, 844), 2.0),
  ]) {
    testWidgets(
      'ごはん画面：${size.width.toInt()}×${size.height.toInt()}・文字 $text 倍、おなかいっぱい・上限でも切れない（送れる）',
      (t) async {
        final ids = await open(t, size: size, text: text);
        await t.runAsync(() async {
          for (final f in ['kinomi', 'ninjin', 'osakana', 'mystery_berry']) {
            await store().debugAddFood(f);
          }
          await store().debugSetSatiety(100, petId: ids[1]);
          await store().db.rawDatabase.update(
            'pets',
            {'food_growth_date': '2026-12-21', 'food_growth_today': 500},
            where: 'id = ?',
            whereArgs: [ids[1]],
          );
        });
        await t.tap(icon(ids[1]));
        await settle(t, 4);
        await t.ensureVisible(find.text('ごはん').first);
        await settle(t, 2);
        await t.tap(find.text('ごはん').first);
        await settle(t, 4);
        await t.pump(const Duration(milliseconds: 400));
        // 1 つでもはみ出すと、テストは そこで失敗する（RenderFlex overflowed）
        expect(t.takeException(), isNull);
        expect(find.textContaining('おなかいっぱい'), findsWidgets);
        final last = find.textContaining('？の木の実 ×1');
        await t.ensureVisible(last);
        await settle(t, 2);
        expect(t.getRect(last).bottom, lessThanOrEqualTo(size.height));
        // 2 行目（満腹・そだち）が札の中に収まって見える（切られない）
        for (final id in ['kinomi', 'ninjin', 'osakana']) {
          final chip = find.byKey(Key('feed-chip-$id'));
          await t.ensureVisible(chip);
          await settle(t, 1);
          final box = t.getRect(chip);
          final line = t.getRect(
            find.descendant(
              of: chip,
              matching: find.textContaining('そだち ―（おなかいっぱい）'),
            ),
          );
          expect(box.contains(line.topLeft), isTrue, reason: id);
          expect(line.bottom, lessThanOrEqualTo(box.bottom), reason: id);
          expect(box.right, lessThanOrEqualTo(size.width), reason: id);
          expect(
            t.getSemantics(chip),
            isSemantics(isButton: true, hasTapAction: true),
            reason: id,
          );
        }
        await close(t);
      },
    );
  }

  testWidgets('そだち +N：狭い画面・文字 2 倍でも、ホームの画面の中に収まる', (t) async {
    const size = Size(320, 568);
    final ids = await open(t, size: size, text: 2.0);
    await t.runAsync(() async {
      await store().debugAddFood('osakana');
      await store().debugSetSatiety(20, petId: ids[1]);
    });
    await t.tap(icon(ids[1]));
    await settle(t, 4);
    await t.ensureVisible(find.text('ごはん').first);
    await settle(t, 2);
    await t.tap(find.text('ごはん').first);
    await settle(t, 4);
    await t.pump(const Duration(milliseconds: 400));
    final e0 = pet(ids[1]).energy;
    await t.ensureVisible(find.byKey(const Key('feed-chip-osakana')));
    await settle(t, 2);
    await t.tap(find.byKey(const Key('feed-chip-osakana')));
    await settle(t, 10);
    expect(pet(ids[1]).energy, e0 + 360);
    await t.pump(
      LivelyPetController.eatFor + const Duration(milliseconds: 200),
    );
    final f = find.byKey(const Key('grow-float'));
    expect(f, findsOneWidget);
    final r = t.getRect(f);
    expect(r.left, greaterThanOrEqualTo(0));
    expect(r.right, lessThanOrEqualTo(size.width));
    // 文字が自分の箱からはみ出して描かれていない（箱が画面の中でも、文字が外へ出るのを防ぐ）
    final p = t.renderObject<RenderParagraph>(f);
    expect(
      p.getMaxIntrinsicWidth(double.infinity),
      lessThanOrEqualTo(p.size.width + 0.5),
    );
    await close(t);
  });

  testWidgets('しまタブの点（Step 4）：新しいエリア・受け取っていないおみやげ。見る・受け取ると消える', (t) async {
    await open(t);
    bool dot() =>
        t.widget<Badge>(find.byKey(const Key('island-tab-dot'))).isLabelVisible;
    await t.runAsync(() => store().markIslandSeen());
    await t.runAsync(() => store().claimIslandFinds());
    await settle(t, 4);
    expect(dot(), isFalse);
    // 新しいエリアが開いた（まだ見ていない）
    await t.runAsync(() => store().debugUnlockArea('forest'));
    await settle(t, 4);
    expect(dot(), isTrue);
    // 点だけ（文字は出さない）
    expect(
      t.widget<Badge>(find.byKey(const Key('island-tab-dot'))).label,
      isNull,
    );
    await t.runAsync(() => store().markIslandSeen());
    await settle(t, 4);
    expect(dot(), isFalse);
    // 島のおみやげ（受け取るまで）
    await t.runAsync(() => store().debugExploreDays(1, 10000, always: true));
    await settle(t, 4);
    expect(dot(), isTrue);
    await t.runAsync(() => store().claimIslandFinds());
    await settle(t, 4);
    expect(dot(), isFalse);
    await close(t);
  });

  testWidgets('なかま：👣 いっしょにおさんぽ中・この子とおさんぽする・ⓘ で説明', (t) async {
    final ids = await open(t, pets: 3);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(home: PetsScreen()),
      ),
    );
    await settle(t, 4);
    expect(find.text('👣 いっしょにおさんぽ中'), findsOneWidget);
    expect(find.text('この子とおさんぽする'), findsNWidgets(2));
    expect(find.textContaining('パートナー'), findsNothing);
    await t.tap(find.byKey(const Key('pets-partner-info')));
    await settle(t, 2);
    expect(find.text(HelpTopics.partner.title), findsOneWidget);
    await closeDialog(t);
    await t.tap(find.byKey(Key('walk-with-${ids[1]}')));
    await settle(t, 2);
    expect(find.text('${pet(ids[1]).name}とおさんぽする？'), findsOneWidget);
    expect(partner(), ids[0], reason: '確認の前には替わらない');
    await t.tap(find.byKey(const Key('walk-with-ok')));
    await settle(t, 8);
    expect(partner(), ids[1]);
    expect(find.text('${pet(ids[1]).name}とおさんぽすることになったよ！'), findsOneWidget);
    await close(t);
  });

  testWidgets('おさんぽの確認のあと、歩数を読めなければ、いままでの確認も出る', (t) async {
    final ids = await open(t, pets: 2);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(home: PetsScreen()),
      ),
    );
    await settle(t, 4);
    await t.runAsync(() => c.read(healthPermissionProvider.notifier).check());
    expect(c.read(healthPermissionProvider).canReadSteps, isTrue);
    health.setFailure();
    clock.advance(const Duration(minutes: 1)); // 30 秒の省略を越える
    await t.tap(find.byKey(Key('walk-with-${ids[1]}')));
    await settle(t, 2);
    await t.tap(find.byKey(const Key('walk-with-ok')));
    await settle(t, 6);
    expect(find.text('歩数を読みこめませんでした'), findsOneWidget);
    await t.tap(find.text('あとにする'));
    await settle(t, 6);
    expect(partner(), ids[0], reason: '「あとにする」なら替わらない');
    // もう一度：「替える」なら替わる
    await t.tap(find.byKey(Key('walk-with-${ids[1]}')));
    await settle(t, 2);
    await t.tap(find.byKey(const Key('walk-with-ok')));
    await settle(t, 6);
    await t.tap(find.text('替える'));
    await settle(t, 8);
    expect(partner(), ids[1]);
    await close(t);
  });

  // 小さい画面・大きい文字（Ver.2.1 追加調整）：縮めすぎず、折り返し・縦スクロールで収める
  testWidgets('幅 320・文字 2 倍：はみ出さない。名前を切らず、おさんぽボタンも押せる', (t) async {
    final ids = await open(t, size: const Size(320, 568), text: 2);
    expect(t.takeException(), isNull, reason: 'はみ出し（RenderFlex overflow）がない');
    expect(find.byKey(const Key('status-card-stacked')), findsOneWidget);
    // ペットはなでられる大きさ
    expect(
      t.widget<LivelyPet>(find.byType(LivelyPet).first).size,
      greaterThanOrEqualTo(64),
    );
    // 相棒の名前は「…」で切れない
    final name = find.text(pet(ids[0]).name).first;
    final p = t.renderObject<RenderParagraph>(name);
    expect(p.didExceedMaxLines, isFalse);
    // ほかの子へ切り替えて、おさんぽボタンまでスクロールして押せる
    await t.tap(icon(ids[1]));
    await settle(t, 4);
    final walk = find.byKey(const Key('home-walk-with'));
    expect(walk, findsOneWidget);
    await t.ensureVisible(walk);
    await settle(t, 2);
    await t.tap(walk);
    await settle(t, 2);
    expect(find.byKey(const Key('walk-with-ask')), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.byKey(const Key('walk-with-ok')));
    await settle(t, 8);
    expect(partner(), ids[1]);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('ふつうの画面（390×844・文字 1 倍）：いままでの並びのまま', (t) async {
    await open(t);
    expect(find.byKey(const Key('status-card-stacked')), findsNothing);
    expect(find.byKey(const Key('name-plate-compact')), findsNothing);
    // 歩数カードと連続記録は横に並ぶ
    final streak = t.getRect(find.byKey(const Key('rest-ticket-help')));
    expect(streak.left, greaterThan(390 / 2), reason: '連続記録は歩数カードの右');
    expect(streak.top, lessThan(80), reason: '上の段にある（下の段に積まない）');
    await close(t);
  });
}
