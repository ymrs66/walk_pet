import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/audio/audio_catalog.dart';
import '../../../domain/audio/audio_service.dart';
import '../../../domain/services/ad_policy.dart';
import '../../../domain/services/ads_bootstrap_service.dart';
import '../../providers/audio_providers.dart';
import '../../providers/ad_providers.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../providers/tab_request.dart';
import '../../widgets/ads/anchored_banner_ad.dart';
import '../island/island_events_screen.dart';
import '../island/island_screen.dart';
import '../inventory_screen.dart';
import 'bond_overlay.dart';
import 'collection_reveal.dart';
import 'evolution_overlay.dart';
import 'find_notice_host.dart';
import 'home_tab.dart';
import 'notice_gate.dart';
import 'records_screen.dart';
import 'zukan_screen.dart';

/// 届いていて、まだ見せていないおみやげがあるか
final hasSouvenirsProvider = FutureProvider.autoDispose<bool>((ref) async {
  ref.watch(gameStateProvider.select((s) => s.revision));
  final s = await ref.read(gameActionsProvider).pendingSouvenirs();
  return !s.isEmpty;
});

/// 新しいゲーム画面の土台（Phase 2a）：ホーム・もちもの・図鑑・きろく と、下に固定のバナー。
///
/// 同期・おみやげ・広告の準備は、これまでと同じく [HomeScreen] が行う（ルールは 1 つ）。
class GameHomeShell extends ConsumerStatefulWidget {
  const GameHomeShell({
    super.key,
    required this.adsReady,
    required this.onWatchRewarded,
    required this.onShowSouvenirs,
    required this.onRequestPermission,
  });

  final bool adsReady;
  final Future<void> Function() onWatchRewarded;
  final Future<void> Function() onShowSouvenirs;
  final Future<void> Function() onRequestPermission;

  @override
  ConsumerState<GameHomeShell> createState() => _GameHomeShellState();
}

/// タブの順：ホーム・しま・もちもの・図鑑・きろく
const _island = 1;
const _inventory = 2;

class _GameHomeShellState extends ConsumerState<GameHomeShell> {
  int _tab = 0;
  DateTime? _fedAtWhenOpened;

  void _select(int i) {
    final from = _tab;
    setState(() => _tab = i);
    if (i == _inventory) {
      _fedAtWhenOpened = ref.read(gameStateProvider).lastFedAt;
    }
    // もちものでごはんをあげてからホームに戻ったとき：条件を満たせばインタースティシャル
    // （条件は AdPolicy。進化の演出中・演出待ちは出さない）。
    // **全画面広告を出すのはここだけ**。遊びやすさのため、ほかの画面には広げない（報告書 107）
    if (from == _inventory && i == 0) {
      final fed = ref.read(gameStateProvider).lastFedAt;
      if (fed != null && fed != _fedAtWhenOpened) _maybeShowInterstitial();
    }
  }

  Future<AdBlock?> _maybeShowInterstitial() => ref
      .read(interstitialControllerProvider)
      .maybeShow(
        placement: 'inventory_to_home',
        // 演出の最中・これから出る演出（パートナー以外の進化もふくむ。Ver.2.1）があれば出さない
        screenBusy:
            evolutionShowing.value ||
            islandRevealShowing.value ||
            islandRewardShowing.value ||
            bondShowing.value ||
            collectionShowing.value ||
            collectionWaiting(ref.read(collectionProvider)) ||
            NoticeGate.celebrationWaiting(ref.read(petsProvider)),
        canStillShow: () =>
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed &&
            !evolutionShowing.value &&
            !bondShowing.value &&
            !collectionShowing.value,
      );

  /// メイン BGM（Phase 4o）。**タブでは変えない**。変わるのは、パートナーの交代と曲の設定だけ
  List<String>? _songs;

  void _syncBgm() {
    final songs = ref.watch(mainSongsProvider);
    if (listEquals(songs, _songs)) return;
    _songs = songs;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(audioServiceProvider).setScene(BgmTrack.home, prefer: songs);
      }
    });
  }

  @override
  void dispose() {
    // 画面を閉じたら BGM も止める（ref は dispose の中では使えないので先に取る）
    _audio?.setScene(null);
    super.dispose();
  }

  AudioService? _audio;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _audio = ref.read(audioServiceProvider);
  }

  @override
  Widget build(BuildContext context) {
    _syncBgm();
    // ほかの画面からのタブの切り替え（下のナビを押したときと同じ道筋）
    ref.listen(tabRequestProvider, (_, r) {
      if (r != null && r.tab.index != _tab) _select(r.tab.index);
    });
    final hasSouvenirs = ref.watch(hasSouvenirsProvider).valueOrNull ?? false;
    final islandDot = ref.watch(islandTabDotProvider);
    return Scaffold(
      body: Stack(
        children: [
          IndexedStack(
            index: _tab,
            children: [
              TickerMode(
                enabled: _tab == 0,
                child: HomeTab(
                  active: _tab == 0,
                  onWatchRewarded: widget.onWatchRewarded,
                  onShowSouvenirs: widget.onShowSouvenirs,
                  onRequestPermission: widget.onRequestPermission,
                  hasSouvenirs: hasSouvenirs,
                ),
              ),
              // ほかのタブは、選んでいる間だけ動かす（アニメーションを止める）
              TickerMode(
                enabled: _tab == _island,
                child: IslandScreen(active: _tab == _island),
              ),
              TickerMode(
                enabled: _tab == _inventory,
                child: const InventoryScreen(),
              ),
              TickerMode(enabled: _tab == 3, child: const ZukanScreen()),
              TickerMode(enabled: _tab == 4, child: const RecordsScreen()),
            ],
          ),
          // 島の発見のお知らせ（どのタブでも上に重ねる。Phase 6-3d）
          FindNoticeHost(tab: ShellTab.values[_tab]),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // バナー広告：画面の下に固定（ナビの上）。ホームが他の画面に隠れている間は破棄する
          ValueListenableBuilder<int>(
            valueListenable: AdsBootstrapService.consentRevision,
            builder: (context, revision, _) => ValueListenableBuilder<bool>(
              valueListenable: AdsBootstrapService.adsAllowed,
              builder: (context, allowed, _) => AnchoredBannerAd(
                key: ValueKey(revision),
                enabled:
                    widget.adsReady &&
                    allowed &&
                    (ModalRoute.of(context)?.isCurrent ?? true),
              ),
            ),
          ),
          NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: _select,
            height: 64,
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: 'ホーム',
              ),
              // 新しいエリア・受け取っていないおみやげ：点だけ（Ver.2.1 Step 4）
              NavigationDestination(
                icon: Badge(
                  key: const Key('island-tab-dot'),
                  isLabelVisible: islandDot,
                  smallSize: 9,
                  child: const Icon(Icons.landscape_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible: islandDot,
                  smallSize: 9,
                  child: const Icon(Icons.landscape),
                ),
                label: 'しま',
                tooltip: islandDot ? 'しま（新しいこと があります）' : 'しま',
              ),
              const NavigationDestination(
                icon: Icon(Icons.inventory_2_outlined),
                selectedIcon: Icon(Icons.inventory_2),
                label: 'もちもの',
              ),
              NavigationDestination(
                icon: Icon(Icons.menu_book_outlined),
                selectedIcon: Icon(Icons.menu_book),
                label: '図鑑',
              ),
              NavigationDestination(
                icon: Icon(Icons.event_note_outlined),
                selectedIcon: Icon(Icons.event_note),
                label: 'きろく',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
