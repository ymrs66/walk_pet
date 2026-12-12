import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/clock.dart';
import '../../../domain/audio/audio_catalog.dart';
import '../../../domain/audio/audio_service.dart';
import '../../../domain/services/ad_policy.dart';
import '../../../domain/services/ads_bootstrap_service.dart';
import '../../providers/audio_providers.dart';
import '../../widgets/pet2/day_background.dart';
import '../../providers/ad_providers.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/ads/anchored_banner_ad.dart';
import '../island/island_events_screen.dart';
import '../island/island_screen.dart';
import '../inventory_screen.dart';
import 'evolution_overlay.dart';
import 'home_tab.dart';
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

  /// いまのタブを開いたとき、今回の利用が始まってからどれだけたっていたか（候補の試し用）
  Duration _openedAt = Duration.zero;

  void _select(int i) {
    final from = _tab;
    setState(() => _tab = i);
    if (ref.read(interstitialTrialProvider)) {
      _tryCandidate(from, i);
      return;
    }
    if (i == _inventory) {
      _fedAtWhenOpened = ref.read(gameStateProvider).lastFedAt;
    }
    // もちものでごはんをあげてからホームに戻ったとき：条件を満たせばインタースティシャル
    // （回数・間隔の上限は従来どおり。進化の演出中・演出待ちは出さない）
    if (from == _inventory && i == 0) {
      final fed = ref.read(gameStateProvider).lastFedAt;
      if (fed != null && fed != _fedAtWhenOpened) _maybeShowInterstitial(from);
    }
  }

  static const _placements = [
    'home',
    'island_to_home',
    'inventory_to_home',
    'zukan_to_home',
    'records_to_home',
  ];

  Future<AdBlock?> _maybeShowInterstitial(int from) => ref
      .read(interstitialControllerProvider)
      .maybeShow(
        placement: _placements[from],
        screenBusy:
            evolutionShowing.value ||
            islandRevealShowing.value ||
            islandRewardShowing.value ||
            ref.read(growthProvider).evolutionPending,
        canStillShow: () =>
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed &&
            !evolutionShowing.value,
      );

  /// 表示場所の候補（[InterstitialCandidate]。開発用データ ＋ テスト広告だけ）：
  /// 20 秒以上見た画面からホームに戻ったとき。見た時間に、アプリを離れていた間は含めない
  Future<void> _tryCandidate(int from, int to) async {
    final usage = ref.read(adUsageTrackerProvider).usage;
    final now = AppClock.now().difference(usage.sessionStart);
    final stay = now - _openedAt;
    _openedAt = now;
    if (from == 0 || from == to) return;
    final result = ref.read(interstitialTrialResultProvider.notifier);
    if (!InterstitialCandidate.stayedEnough(stay)) {
      result.state = '${_placements[from]}：出さない（見た時間 ${stay.inSeconds} 秒）';
      return;
    }
    await ref.read(interstitialControllerProvider).recordAction();
    if (to != 0 || !mounted || _tab != 0) return;
    final block = await _maybeShowInterstitial(from);
    result.state =
        '${_placements[from]}：${block == null ? '出した' : '出さない（${block.name}）'}';
  }

  /// いまの場面の BGM（Phase 4c）。ホーム（夜は夜の曲）・しまで切り替え、ほかのタブでは前の曲を続ける
  BgmTrack? _scene;
  List<String> _prefer = const [];

  void _syncBgm() {
    final night =
        (ref.read(dayPhaseOverrideProvider) ?? DayPhaseX.of(AppClock.now())) ==
        DayPhase.night;
    // パートナーの交代・曲の設定が変わったら、ホームではすぐに切り替える
    final home = ref.watch(homeSongsProvider(night));
    final (scene, prefer) = switch (_tab) {
      0 => (BgmTrack.home, home),
      _island => (BgmTrack.island, const <String>[]),
      _ => _scene == null ? (BgmTrack.home, home) : (_scene!, _prefer),
    };
    if (scene == _scene && listEquals(prefer, _prefer)) return;
    _scene = scene;
    _prefer = prefer;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(audioServiceProvider).setScene(_scene, prefer: _prefer);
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
    final hasSouvenirs = ref.watch(hasSouvenirsProvider).valueOrNull ?? false;
    return Scaffold(
      body: IndexedStack(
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
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: 'ホーム',
              ),
              NavigationDestination(
                icon: Icon(Icons.landscape_outlined),
                selectedIcon: Icon(Icons.landscape),
                label: 'しま',
              ),
              NavigationDestination(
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
