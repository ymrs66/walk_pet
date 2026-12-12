// インタースティシャルが出る回数の見積もりと、出す場所（報告書 106・107）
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
typedef Step = ({String screen, int sec, int feeds});

Step at(String screen, int sec, {int feeds = 0}) =>
    (screen: screen, sec: sec, feeds: feeds);

/// 1 日ぶんの使い方（1 行が 1 回の起動）を流して、広告が出る回数を数える
int simulate(List<List<Step>> day) {
  const policy = AdPolicy();
  var now = DateTime(2026, 12, 12, 7);
  var actions = 0, shown = 0, opens = 10;
  DateTime? last;
  var play = Duration.zero;
  for (final session in day) {
    opens++;
    final start = now;
    var from = 'home', fed = false;
    for (final s in session) {
      if (s.screen == 'home' && from != 'home') {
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
        if (from == 'inventory' && fed && block == null) {
          shown++;
          actions = 0;
          last = now;
        }
      }
      now = now.add(Duration(seconds: s.sec));
      play += Duration(seconds: s.sec); // 多めに見て、全部を操作時間とする
      from = s.screen;
      fed = s.feeds > 0;
      if (s.screen == 'inventory') actions += s.feeds;
    }
    now = now.add(const Duration(hours: 3));
  }
  return shown;
}

void main() {
  test('見積もり：短い利用・タブの連打では出ない。ふつうは 1 回まで、長く遊ぶ日だけ 2 回', () {
    final quick = [
      for (var i = 0; i < 4; i++)
        [at('home', 15, feeds: 1), at('island', 10), at('home', 5)],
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
          at('island', 45),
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
            at('island', 60),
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
        e.key: simulate(e.value),
    };
    printOnFailure('$result');
    expect(result, {
      '短い確認 4 回': 0,
      'タブの連打': 0,
      'ふつう 3 回': 0,
      'もちもので ごはん 3 回': 1,
      '長く遊ぶ 5 回': 2,
    });
  });

  group('出す場所', () {
    late _Recorder rec;
    late DateTime now;

    Future<void> open(WidgetTester t) async {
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
    }

    Future<void> visit(WidgetTester t, String tab, int sec) async {
      await t.tap(find.text(tab).last);
      await t.pump(const Duration(milliseconds: 50));
      now = now.add(Duration(seconds: sec));
      await t.tap(find.text('ホーム').last);
      await t.pump(const Duration(milliseconds: 50));
    }

    testWidgets('図鑑・しま・きろく・ごはんをあげていないもちものから戻っても、広告の判定をしない', (t) async {
      await open(t);
      for (final tab in ['図鑑', 'しま', 'きろく', 'もちもの']) {
        await visit(t, tab, 60);
      }
      expect(rec.placements, isEmpty);
      expect(rec.actions, 0);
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
