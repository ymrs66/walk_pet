// インタースティシャルの表示場所の候補（報告書 104 §4）。採用前の見積もりと、試す仕組み
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/core/clock.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/services/ad_policy.dart';
import 'package:walk_pet/domain/services/interstitial_controller.dart';
import 'package:walk_pet/presentation/providers/ad_providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';

import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

/// 1 回の行動：その画面にいた秒数と、した操作
typedef Step = ({String screen, int sec, int feeds, int claims});

Step at(String screen, int sec, {int feeds = 0, int claims = 0}) =>
    (screen: screen, sec: sec, feeds: feeds, claims: claims);

/// 1 日ぶんの使い方（1 行が 1 回の起動）を流して、広告が出る回数を数える
int simulate(List<List<Step>> day, {required bool candidate}) {
  const policy = AdPolicy();
  var now = DateTime(2026, 12, 12, 7);
  var actions = 0, shown = 0, opens = 10;
  DateTime? last;
  var play = Duration.zero;
  for (final session in day) {
    opens++;
    final start = now;
    var from = 'home', fed = false, stay = 0;
    for (final s in session) {
      if (s.screen == 'home' && from != 'home') {
        final try_ = candidate
            ? InterstitialCandidate.stayedEnough(Duration(seconds: stay))
            : from == 'inventory' && fed;
        final block = policy.checkInterstitial(
          now: now,
          usage: AdUsage(
            firstUseDate: '2026-12-01',
            openCount: opens,
            sessionStart: start,
            actionsToday: actions,
            playToday: play,
          ),
          history: AdHistoryStats(
            interstitialsToday: shown,
            lastFullScreenAt: last,
            lastInterstitialAt: last,
          ),
          fullScreenBusy: false,
          screenBusy: false,
          loaded: true,
        );
        if (try_ && block == null) {
          shown++;
          actions = 0;
          last = now;
        }
      }
      now = now.add(Duration(seconds: s.sec));
      play += Duration(seconds: s.sec); // 多めに見て、全部を操作時間とする
      from = s.screen;
      stay = s.sec;
      fed = s.feeds > 0;
      if (s.screen == 'inventory' || candidate) actions += s.feeds;
      if (candidate) {
        actions += s.claims;
        if (s.screen != 'home' && s.sec >= 20) actions++;
      }
    }
    now = now.add(const Duration(hours: 3));
  }
  return shown;
}

void main() {
  test('見積もり：短い利用・タブの連打では出ない。ふつうは 1 回、長く遊ぶ日だけ 2 回', () {
    final quick = [
      for (var i = 0; i < 4; i++)
        [at('home', 15, feeds: 1), at('island', 10, claims: 1), at('home', 5)],
    ];
    final tapping = [
      [
        for (var i = 0; i < 60; i++) ...[
          at(['island', 'zukan', 'inventory', 'records'][i % 4], 1),
          at('home', 1),
        ],
      ],
    ];
    final normal = [
      for (var i = 0; i < 3; i++)
        [
          at('home', 40, feeds: 1),
          at('island', 45, claims: 1),
          at('home', 20),
          at('zukan', 30),
          at('home', 15),
        ],
    ];
    final bagUser = [
      for (var i = 0; i < 3; i++)
        [at('home', 40), at('inventory', 40, feeds: 2), at('home', 30)],
    ];
    final long = [
      for (var i = 0; i < 5; i++)
        [
          at('home', 60, feeds: 2),
          for (var k = 0; k < 4; k++) ...[
            at('island', 60, claims: 1),
            at('home', 60),
            at('zukan', 60),
            at('home', 30),
            at('inventory', 30, feeds: 1),
            at('home', 30),
          ],
        ],
    ];
    final result = {
      for (final e in {
        '短い確認 4 回': quick,
        'タブの連打': tapping,
        'ふつう 3 回': normal,
        'もちもので ごはん 3 回': bagUser,
        '長く遊ぶ 5 回': long,
      }.entries)
        e.key: (
          simulate(e.value, candidate: false),
          simulate(e.value, candidate: true),
        ),
    };
    printOnFailure('$result');
    expect(result, {
      '短い確認 4 回': (0, 0),
      'タブの連打': (0, 0),
      'ふつう 3 回': (0, 1),
      'もちもので ごはん 3 回': (1, 1),
      '長く遊ぶ 5 回': (2, 2),
    });
  });

  group('試す仕組み', () {
    late _Recorder rec;
    late DateTime now;

    Future<ProviderContainer> open(
      WidgetTester t, {
      required bool trial,
    }) async {
      now = DateTime(2026, 12, 12, 12);
      AppClock.setForTesting(() => now);
      addTearDown(AppClock.reset);
      final prefs = await preparePrefs({
        'ad_first_use_date': '2026-12-01',
        'ad_open_count': 9,
      });
      const pet = PetGrowth(
        id: 'a',
        speciesId: 'sanpodori',
        name: 'ぴよすけ',
        stage: GrowthStage.adult,
        branch: 'genki',
        energy: 90000,
        affinity: 30,
        stageSeen: GrowthStage.adult,
        isPartner: true,
        form: 'normal',
        createdAt: '2026-12-01',
      );
      final c = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          healthRepositoryProvider.overrideWithValue(FakeHealthRepository()),
          growthProvider.overrideWithValue(pet),
          petsProvider.overrideWithValue(const [pet]),
          growthSupportedProvider.overrideWithValue(true),
          boostsProvider.overrideWithValue(const []),
          if (trial) interstitialTrialProvider.overrideWithValue(true),
          interstitialControllerProvider.overrideWith(
            (ref) => rec = _Recorder(
              store: ref.watch(gameStoreProvider),
              tracker: ref.watch(adUsageTrackerProvider),
              gate: FullScreenAdGate(),
              shower: null,
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      c.read(interstitialControllerProvider);
      await t.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => t.binding.setSurfaceSize(null));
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
      await t.pump(const Duration(milliseconds: 50));
      return c;
    }

    Future<void> visit(WidgetTester t, String tab, int sec) async {
      await t.tap(find.text(tab).last);
      await t.pump(const Duration(milliseconds: 50));
      now = now.add(Duration(seconds: sec));
      await t.tap(find.text('ホーム').last);
      await t.pump(const Duration(milliseconds: 50));
    }

    testWidgets('オフ（通常）：図鑑・しま・きろくから戻っても、広告の判定をしない', (t) async {
      await open(t, trial: false);
      for (final tab in ['図鑑', 'しま', 'きろく', 'もちもの']) {
        await visit(t, tab, 60);
      }
      expect(rec.placements, isEmpty);
      expect(rec.actions, 0);
    });

    testWidgets('オン：20 秒以上見た画面から戻ったときだけ判定する', (t) async {
      final c = await open(t, trial: true);
      for (final tab in ['図鑑', 'しま', 'きろく', 'もちもの']) {
        await visit(t, tab, 19);
      }
      expect(rec.placements, isEmpty);
      for (final tab in ['図鑑', 'しま', 'きろく', 'もちもの']) {
        await visit(t, tab, 20);
      }
      expect(rec.placements, [
        'zukan_to_home',
        'island_to_home',
        'records_to_home',
        'inventory_to_home',
      ]);
      expect(rec.actions, 4);
      expect(
        c.read(interstitialTrialResultProvider),
        'inventory_to_home：出さない（disabled）',
      );
    });

    test('スイッチを入れても、開発用データでなければ動かない', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(interstitialTrialSwitchProvider.notifier).state = true;
      expect(c.read(interstitialTrialProvider), isFalse);
    });
  });
}

class _Recorder extends InterstitialController {
  _Recorder({
    required super.store,
    required super.tracker,
    required super.gate,
    required super.shower,
  });

  final placements = <String>[];
  int actions = 0;

  @override
  Future<void> recordAction() async => actions++;

  @override
  Future<AdBlock?> maybeShow({
    required String placement,
    bool screenBusy = false,
    bool Function()? canStillShow,
  }) async {
    placements.add(placement);
    return AdBlock.disabled;
  }
}
