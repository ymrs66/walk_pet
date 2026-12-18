import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models/step_state.dart' as models;
import '../../data/models/streak_state.dart';
import '../../data/models/health_permission_status.dart';
import '../../core/clock.dart';
import '../../core/config/debug_config.dart';
import '../../core/config/ad_config.dart';
import '../../domain/services/ads_bootstrap_service.dart';
import '../../domain/services/step_sync_coordinator.dart';
import '../../domain/services/reward_service.dart';
import '../../data/models/food.dart';
import '../providers/ad_providers.dart';
import '../providers/providers.dart';
import '../widgets/ads/anchored_banner_ad.dart';
import '../widgets/debug_panel.dart';
import '../widgets/home/reward_section.dart';
import '../widgets/home/inventory_shortcut.dart';
import '../widgets/home/next_goal_banner.dart';
import '../widgets/home/permission_request_section.dart';
import '../widgets/home/step_section.dart';
import '../widgets/home/home_dialogs.dart';
import '../widgets/home/pet_section.dart';
import '../../domain/services/interstitial_ad_manager.dart';
import '../../domain/services/rewarded_reward_flow.dart';
import 'inventory_screen.dart';
import 'game/game_home_shell.dart';
import '../providers/growth_providers.dart';

/// ホーム画面
///
/// v0.1 TestFlight 確認観点:
/// - 今日何をすると良いか分かる（歩数 → 報酬 → 餌やり）
/// - 「歩いた → 報酬受取 → 餌やり」の流れが迷わずできる
/// - 余計な未実装感が出ない
/// - 含む機能: オンボーディング / 歩数 / 報酬 / 在庫 / 餌やり / 成長 / 感情
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with WidgetsBindingObserver {
  bool _isRequestingPermission = false;

  /// 同意の確認と広告 SDK の初期化が終わり、広告を要求してよい
  bool _adsReady = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.read(adUsageTrackerProvider).onLaunch();
    _watchMidnight();
    Future.microtask(() async {
      // 変身期限・権限・歩数・連続記録・報酬をまとめて同期（Phase 1a 手順5）
      final result = await _sync(SyncReason.launch);
      if (!mounted) return;
      if (result != null) _showFormExpiredIfNeeded(result);
      // 連続ボーナスも、おさんぽのおみやげにまとめて表示する
      await _showSouvenirsIfAny();
      if (!mounted) return;
      ref.read(emotionProvider.notifier).refresh();
      showIntroIfNeeded(context, ref, isMounted: () => mounted);
      // 広告初期化 (権限導線の後に直列実行)
      await _initAdsAndLoadBanner();
    });
  }

  /// 同意の確認 → 広告SDK初期化 → バナー・動画・インタースティシャルの事前読み込み
  Future<void> _initAdsAndLoadBanner() async {
    final ready = await AdsBootstrapService.ensureInitialized(context);
    if (!mounted || !ready) return;
    setState(() => _adsReady = true);
    ref.read(rewardedShowerProvider).loadRewarded();
    final interstitial = ref.read(interstitialShowerProvider);
    if (interstitial is InterstitialAdManager) interstitial.load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final tracker = ref.read(adUsageTrackerProvider);
    if (state == AppLifecycleState.paused) tracker.onPaused();
    if (state == AppLifecycleState.resumed) {
      tracker.onResumed();
      _onResumed();
      _watchMidnight();
    } else if (state == AppLifecycleState.paused) {
      _midnight?.cancel();
    }
  }

  Timer? _midnight;

  /// 開いたまま 0 時を過ぎたら、1 回だけ同期して新しい日に切り替える（Phase 6-5）
  void _watchMidnight() {
    _midnight?.cancel();
    final now = AppClock.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(
      next.difference(now) + const Duration(seconds: 1),
      () async {
        if (!mounted) return;
        _watchMidnight();
        await _onResumed();
      },
    );
  }

  Future<void> _onResumed() async {
    unawaited(_stopAdsIfMovedToEurope());
    // 30秒以内の再実行は省略される（日付が変わった・前回失敗した場合は省略しない）
    final result = await _sync(SyncReason.resume);
    if (result != null && mounted) _showFormExpiredIfNeeded(result);
    await _showSouvenirsIfAny();
  }

  Future<void> _stopAdsIfMovedToEurope() async {
    if (!await AdsBootstrapService.stopIfMovedToEurope() || !mounted) return;
    refreshAdsAfterConsentChange(
      ref.read(rewardedShowerProvider),
      ref.read(interstitialShowerProvider),
      false,
    );
  }

  bool _showingSouvenirs = false;

  /// 自動で付与したおみやげを、まとめて 1 回だけ表示する。
  /// 付与はもう済んでいる（表示の途中で閉じても失われない。次回また表示する）。
  /// ホームが前面にないとき（もちもの・ダイアログ・全画面広告の表示中）は次の機会に。
  Future<void> _showSouvenirsIfAny() async {
    if (_showingSouvenirs || !mounted) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final actions = ref.read(gameActionsProvider);
    final souvenirs = await actions.pendingSouvenirs();
    if (souvenirs.isEmpty || !mounted) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    _showingSouvenirs = true;
    try {
      await showSouvenirDialog(context, souvenirs, ref.read(streakProvider));
      await actions.markSouvenirsSeen(souvenirs.upTo);
      if (mounted) {
        cheerPet(ref.read(petJoyProvider.notifier), 'おみやげ、やったー！ いっぱい歩いたね！');
      }
    } finally {
      _showingSouvenirs = false;
    }
  }

  /// 動画を見て食材をもらう（視聴は任意。最後まで見たときだけ受け取れる）
  Future<void> _watchRewardedAd() async {
    // 見る前に確認する（Phase 4。押してすぐ広告が流れないように）
    final remaining = ref.read(adRewardsRemainingProvider);
    final go = await confirmRewardedAd(
      context,
      remaining: remaining,
      description: rewardedRewardDescription(),
    );
    if (!go || !mounted) return;
    final controller = ref.read(adRewardControllerProvider);
    controller.onLateResult = _showRewardMessage;
    final result = await controller.watch('home');
    if (mounted) _showRewardMessage(result);
  }

  void _showRewardMessage(RewardFlowResult result) {
    if (!mounted) return;
    // もらえたときは、パートナーが喜ぶダイアログ（ホームに戻るとホームのペットも喜ぶ）
    if (result.status == RewardFlowStatus.granted && result.foodId != null) {
      final id = result.foodId!;
      showFoodRewardDialog(context, id).then((_) {
        if (!mounted) return;
        cheerPet(
          ref.read(petJoyProvider.notifier),
          '${findFoodById(id)?.name ?? '食材'}をもらった！ やったー！',
        );
      });
      return;
    }
    final message = rewardFlowMessage(result);
    if (message == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  /// 同期の共通の入口。例外が出ても画面は止めない（次の同期で再実行される）。
  Future<HomeSyncResult?> _sync(SyncReason reason) async {
    try {
      return await ref.read(gameActionsProvider).sync(reason);
    } catch (e) {
      debugPrint('[HomeScreen] 同期に失敗 ($reason): $e');
      return null;
    }
  }

  void _showFormExpiredIfNeeded(HomeSyncResult result) {
    if (!result.formExpired) return;
    final petName = ref.read(petProvider).name;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$petNameは元の姿に戻りました'),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 新しいホームのおみやげボタン：届いていれば表示する（ホームが前面のとき）
  Future<void> _showSouvenirsFromButton() => _showSouvenirsIfAny();

  @override
  Widget build(BuildContext context) {
    // Phase 2a：新しいゲーム画面。旧ホームは開発メニューから比較用に表示するだけ
    // （データ・ルールは同じ。同期・おみやげ・広告の準備はこの画面が行う）
    if (!(DevTools.enabled && ref.watch(useOldHomeProvider))) {
      return GameHomeShell(
        adsReady: _adsReady,
        onWatchRewarded: _watchRewardedAd,
        onShowSouvenirs: _showSouvenirsFromButton,
        onRequestPermission: _requestPermission,
      );
    }
    return _buildOldHome(context);
  }

  Widget _buildOldHome(BuildContext context) {
    final pet = ref.watch(petProvider);
    final stepAsync = ref.watch(stepProvider);
    final rewardStatuses = ref.watch(rewardStatusListProvider);
    final permissionStatus = ref.watch(healthPermissionProvider);
    final gameActions = ref.read(gameActionsProvider);
    final emotion = ref.watch(emotionProvider);
    final streak = ref.watch(streakProvider);
    final totalSteps = ref.watch(totalStepsProvider);
    final dialogueContext = ref.watch(dialogueContextProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(DebugConfig.debugMode ? 'あるくペット (v0.1)' : 'あるくペット'),
        actions: [
          IconButton(
            icon: const Icon(Icons.inventory_2),
            tooltip: 'もちもの',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const InventoryScreen()),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: '設定',
            onPressed: () => showSettingsDialog(context, ref),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // デバッグバナー
            if (DebugConfig.showDebugBanner)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.amber.shade300),
                ),
                child: Text(
                  '🛠 DEBUG  ・  steps=${DebugConfig.dummySteps}  ・  emotion=${emotion.name}',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.amber.shade900,
                    fontWeight: FontWeight.w600,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),

            PetSection(
              pet: pet,
              emotion: emotion,
              dialogueContext: dialogueContext,
              onRename: () => showRenamePetDialog(context, ref),
              // 到達済みの目標の数（歩数がわからないときは -1）
              celebrationCount: rewardStatuses.isEmpty
                  ? -1
                  : rewardStatuses
                        .where((r) => r.status != RewardStatusType.locked)
                        .length,
            ),
            const SizedBox(height: 20),
            _buildStepSection(
              permissionStatus,
              stepAsync,
              ref,
              streak,
              totalSteps,
            ),
            const SizedBox(height: 20),
            // 次目標 & 受取可能バナー
            NextGoalBanner(
              rewardStatuses: rewardStatuses,
              currentSteps: stepAsync.valueOrNull?.steps ?? 0,
              stepLoadFailed: stepAsync.valueOrNull?.loadFailed ?? false,
            ),
            const SizedBox(height: 12),
            RewardSection(
              rewardStatuses: rewardStatuses,
              currentSteps: stepAsync.valueOrNull?.steps ?? 0,
              stepLoadFailed: stepAsync.valueOrNull?.loadFailed ?? false,
              onClaim: (foodId) async {
                final success = await gameActions.claimReward(foodId);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(success ? '報酬を受け取りました！' : '受け取れません'),
                      duration: const Duration(seconds: 1),
                    ),
                  );
                }
              },
            ),
            const SizedBox(height: 16),

            // もちもの導線
            InventoryShortcut(
              inventory: ref.watch(inventoryProvider),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const InventoryScreen()),
                );
              },
            ),
            // 動画を見て食材をもらう（もちものの画面と 1 日の回数を共有）
            if (AdConfig.adsEnabled) ...[
              const SizedBox(height: 12),
              HomeRewardedCard(
                remaining: ref.watch(adRewardsRemainingProvider),
                onPressed: _watchRewardedAd,
              ),
            ],
            const SizedBox(height: 20),

            // デバッグパネル (debugMode時のみ)
            const DebugPanel(),
            const SizedBox(height: 12),
          ],
        ),
      ),
      // バナー広告：画面の下に固定（スクロールの中には置かない。Phase 1b-Ads）
      // ホームが他の画面に隠れている間は破棄し、戻ったら読み直す。
      // 同意を変えたら（要求してよい場合だけ）読み直す。
      bottomNavigationBar: ValueListenableBuilder<int>(
        valueListenable: AdsBootstrapService.consentRevision,
        builder: (context, revision, _) => ValueListenableBuilder<bool>(
          valueListenable: AdsBootstrapService.adsAllowed,
          builder: (context, allowed, _) => AnchoredBannerAd(
            key: ValueKey(revision),
            enabled:
                _adsReady &&
                allowed &&
                (ModalRoute.of(context)?.isCurrent ?? true),
          ),
        ),
      ),
    );
  }

  Widget _buildStepSection(
    HealthPermissionStatus permissionStatus,
    AsyncValue<models.StepState> stepAsync,
    WidgetRef ref,
    StreakState streak,
    int totalSteps,
  ) {
    // 許可済み → 歩数表示
    if (permissionStatus.canReadSteps) {
      return StepSection(
        stepAsync: stepAsync,
        streak: streak,
        totalSteps: totalSteps,
        totalSince: ref.watch(
          gameStateProvider.select((s) => s.stepsCountedSince),
        ),
      );
    }

    // 確認中
    if (permissionStatus == HealthPermissionStatus.unknown) {
      return const Card(
        elevation: 2,
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 16),
              // 小さい画面・大きい文字ではみ出さないよう折り返す（手順10の確認で修正）
              Expanded(child: Text('歩数データを確認しています...')),
            ],
          ),
        ),
      );
    }

    // 未許可 / 拒否 / エラー → 許可要求セクション
    return PermissionRequestSection(
      status: permissionStatus,
      isRequesting: _isRequestingPermission,
      onRequest: _requestPermission,
      onSkip: () {
        // 何もしない（カードはそのまま残るが操作は妨げない）
      },
    );
  }

  /// 歩数データの許可を求め、結果を知らせる
  Future<void> _requestPermission() async {
    if (_isRequestingPermission) return;
    setState(() => _isRequestingPermission = true);
    try {
      final result = await ref
          .read(healthPermissionProvider.notifier)
          .request();
      if (!mounted) return;
      if (result.canReadSteps) {
        await _sync(SyncReason.manual);
        if (!mounted) return;
        await _showSouvenirsIfAny();
        if (!mounted) return;
      }
      final message = permissionResultMessage(result);
      if (message != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message.text), duration: message.duration),
        );
      }
    } finally {
      if (mounted) setState(() => _isRequestingPermission = false);
    }
  }
}
