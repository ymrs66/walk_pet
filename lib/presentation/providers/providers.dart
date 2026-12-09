import '../../core/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/datasources/local_datasource.dart';
import '../../data/datasources/health_datasource.dart';
import '../../data/repositories/health_repository.dart';
import '../../data/repositories/game_repository.dart';
import '../../data/repositories/save_repository.dart';
import '../../core/config/debug_config.dart';
import '../../core/pet_dialogue_resolver.dart';
import '../../data/models/step_state.dart';
import '../../data/models/pet.dart';
import '../../data/models/pet_emotion.dart';
import '../../data/models/inventory_item.dart';
import '../../data/models/daily_reward_state.dart';
import '../../data/models/health_permission_status.dart';
import '../../data/models/food.dart';
import '../../data/models/streak_state.dart';
import '../../domain/services/rewarded_ad_limiter.dart';
import '../../domain/services/reward_service.dart';
import '../../domain/services/emotion_service.dart';
import '../../domain/services/streak_service.dart';
import '../../domain/services/step_sync_coordinator.dart';

// =============================================================
// Core Providers (依存注入)
// =============================================================

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('SharedPreferences must be overridden at startup');
});

/// 動画広告の1日の回数制限（手順12）
final rewardedAdLimiterProvider = Provider<RewardedAdLimiter>((ref) {
  return RewardedAdLimiter(ref.watch(sharedPreferencesProvider));
});

final localDatasourceProvider = Provider<LocalDatasource>((ref) {
  return LocalDatasource(ref.watch(sharedPreferencesProvider));
});

final healthDatasourceProvider = Provider<HealthDatasource>((ref) {
  return HealthDatasource();
});

/// HealthRepository の切替:
///   AppMode.dev        → DummyHealthRepository (ダミー歩数)
///   AppMode.testFlight → RealHealthRepository  (実歩数)
///   AppMode.release    → RealHealthRepository  (実歩数)
/// 切替は DebugConfig.currentMode を変更するだけでOK。
final healthRepositoryProvider = Provider<HealthRepository>((ref) {
  if (DebugConfig.debugMode && DebugConfig.useDummyHealth) {
    return DummyHealthRepository(dummySteps: DebugConfig.dummySteps);
  }
  return RealHealthRepository(ref.watch(healthDatasourceProvider));
});

final gameRepositoryProvider = Provider<GameRepository>((ref) {
  return GameRepository(ref.watch(localDatasourceProvider));
});

final saveRepositoryProvider = Provider<SaveRepository>((ref) {
  return SaveRepository(ref.watch(localDatasourceProvider));
});

// =============================================================
// Onboarding Provider
// =============================================================

class OnboardingNotifier extends StateNotifier<bool> {
  final GameRepository _gameRepo;

  OnboardingNotifier(this._gameRepo)
      : super(_gameRepo.isOnboardingCompleted());

  Future<void> complete() async {
    await _gameRepo.setOnboardingCompleted(true);
    state = true;
  }
}

/// 起動した時点で案内（オンボーディング）が済んでいたか。起動中は変わらない（手順12）
final onboardingCompletedAtLaunchProvider = Provider<bool>((ref) {
  return ref.read(localDatasourceProvider).isOnboardingCompleted();
});

final onboardingCompletedProvider =
    StateNotifierProvider<OnboardingNotifier, bool>((ref) {
  return OnboardingNotifier(ref.watch(gameRepositoryProvider));
});

// =============================================================
// Intro Provider
// =============================================================

class IntroNotifier extends StateNotifier<bool> {
  final LocalDatasource _datasource;

  IntroNotifier(this._datasource) : super(_datasource.isIntroShown());

  Future<void> markShown() async {
    await _datasource.setIntroShown(true);
    state = true;
  }
}

final introShownProvider =
    StateNotifierProvider<IntroNotifier, bool>((ref) {
  return IntroNotifier(ref.watch(localDatasourceProvider));
});

// =============================================================
// Health Permission Provider
// =============================================================

class HealthPermissionNotifier extends StateNotifier<HealthPermissionStatus> {
  final HealthRepository _healthRepo;

  /// 以前に許可を求めたことがあるか（オンボーディングで必ず求めているため、その完了で判断）
  final bool Function() _wasRequestedBefore;
  bool _requesting = false; // 多重実行防止
  bool _requestedThisSession = false;

  HealthPermissionNotifier(this._healthRepo,
      {bool Function()? wasRequestedBefore})
      : _wasRequestedBefore = wasRequestedBefore ?? (() => false),
        super(HealthPermissionStatus.unknown);

  /// iOS で OS が判定を返さない場合、要求したことがあれば「要求済み」として歩数の取得を試みる
  HealthPermissionStatus _resolve(HealthPermissionStatus raw) {
    if (raw != HealthPermissionStatus.notDetermined) return raw;
    return (_requestedThisSession || _wasRequestedBefore())
        ? HealthPermissionStatus.requested
        : HealthPermissionStatus.denied;
  }

  /// 権限状態を確認するだけ（ダイアログは出さない）
  Future<void> check() async {
    final result = _resolve(await _healthRepo.checkPermissionStatus());
    debugPrint('[HealthPermission] check() → $result');
    state = result;
  }

  /// requestAuthorization を実行（ダイアログが出る可能性あり）
  Future<HealthPermissionStatus> request() async {
    if (_requesting) {
      debugPrint('[HealthPermission] request() スキップ（実行中）');
      return state;
    }
    _requesting = true;
    try {
      _requestedThisSession = true;
      final result = _resolve(await _healthRepo.requestPermission());
      debugPrint('[HealthPermission] request() → $result');
      state = result;
      return result;
    } finally {
      _requesting = false;
    }
  }

  /// 初回起動用: check → 未許可なら自動で request（1回だけ）
  Future<void> ensureAuthorized() async {
    final checkResult = _resolve(await _healthRepo.checkPermissionStatus());
    debugPrint('[HealthPermission] ensureAuthorized() check → $checkResult');
    state = checkResult;

    if (!checkResult.canReadSteps) {
      debugPrint('[HealthPermission] ensureAuthorized() → request 実行');
      await request();
    }
  }

  /// Android: Health Connect をインストール
  Future<bool> installHealthConnect() async {
    return _healthRepo.installHealthConnect();
  }

  /// Android: Health Connect を開く
  Future<bool> openHealthConnect() async {
    return _healthRepo.openHealthConnect();
  }

  /// Android: アプリ設定を開く (permanentlyDenied 時)
  Future<bool> openAppSettings() async {
    return _healthRepo.openAppSettings();
  }
}

final healthPermissionProvider = StateNotifierProvider<
    HealthPermissionNotifier, HealthPermissionStatus>((ref) {
  return HealthPermissionNotifier(
    ref.watch(healthRepositoryProvider),
    wasRequestedBefore: () =>
        ref.read(localDatasourceProvider).isOnboardingCompleted(),
  );
});

// =============================================================
// Step Provider
// =============================================================

final stepProvider = FutureProvider.autoDispose<StepState>((ref) async {
  final repo = ref.watch(healthRepositoryProvider);
  return repo.getTodaySteps();
});

// =============================================================
// Pet Provider
// =============================================================

class PetNotifier extends StateNotifier<Pet> {
  final GameRepository _gameRepo;

  PetNotifier(this._gameRepo) : super(_gameRepo.loadPet());

  void refresh() {
    state = _gameRepo.loadPet();
  }
}

final petProvider = StateNotifierProvider<PetNotifier, Pet>((ref) {
  return PetNotifier(ref.watch(gameRepositoryProvider));
});

// =============================================================
// Emotion Provider — 最終餌やり時刻から判定
// =============================================================

class EmotionNotifier extends StateNotifier<PetEmotion> {
  final LocalDatasource _datasource;
  DateTime? _debugOverride;

  EmotionNotifier(this._datasource)
      : super(EmotionService.resolve(_datasource.loadLastFedAt()));

  /// 餌やり時に呼ぶ → happy に遷移
  Future<void> onFed() async {
    final now = AppClock.now();
    await _datasource.saveLastFedAt(now);
    _debugOverride = null;
    state = PetEmotion.happy;
  }

  /// 時間経過による再判定
  void refresh() {
    if (_debugOverride != null) return; // デバッグ上書き中は更新しない
    state = EmotionService.resolve(_datasource.loadLastFedAt());
  }

  /// デバッグ: 感情を直接設定
  void debugSetEmotion(PetEmotion emotion) {
    _debugOverride = AppClock.now();
    state = emotion;
  }
}

final emotionProvider =
    StateNotifierProvider<EmotionNotifier, PetEmotion>((ref) {
  return EmotionNotifier(ref.watch(localDatasourceProvider));
});

// =============================================================
// Inventory Provider
// =============================================================

class InventoryNotifier extends StateNotifier<List<InventoryItem>> {
  final GameRepository _gameRepo;

  InventoryNotifier(this._gameRepo) : super(_gameRepo.loadInventory());

  void refresh() {
    state = _gameRepo.loadInventory();
  }
}

final inventoryProvider =
    StateNotifierProvider<InventoryNotifier, List<InventoryItem>>((ref) {
  return InventoryNotifier(ref.watch(gameRepositoryProvider));
});

// =============================================================
// Reward Provider
// =============================================================

class RewardNotifier extends StateNotifier<DailyRewardState> {
  final GameRepository _gameRepo;

  RewardNotifier(this._gameRepo) : super(_gameRepo.loadRewardState());

  void refresh() {
    state = _gameRepo.loadRewardState();
  }
}

final rewardStateProvider =
    StateNotifierProvider<RewardNotifier, DailyRewardState>((ref) {
  return RewardNotifier(ref.watch(gameRepositoryProvider));
});

// =============================================================
// Streak Provider
// =============================================================

class StreakNotifier extends StateNotifier<StreakState> {
  final LocalDatasource _datasource;

  StreakNotifier(this._datasource) : super(_datasource.loadStreak());

  /// streak を更新 (歩数取得時に呼ばれる)
  Future<List<StreakBonus>> updateToday(int todaySteps) async {
    final todayDate = StreakState.dateStringFrom(AppClock.now());
    final updated = StreakService.updateStreak(state, todaySteps, todayDate);

    if (updated.lastSuccessDate != state.lastSuccessDate ||
        updated.currentStreak != state.currentStreak) {
      // streak が変化した場合のみ保存
      await _datasource.saveStreak(updated);
      state = updated;
    }

    // ボーナスチェック
    final bonusResult = StreakService.checkBonus(state);
    return bonusResult.bonuses;
  }

  /// ボーナスを受取済みにする
  Future<void> claimBonus(StreakBonus bonus) async {
    final updated = StreakService.claimBonus(state, bonus);
    await _datasource.saveStreak(updated);
    state = updated;
  }

  void refresh() {
    state = _datasource.loadStreak();
  }
}

final streakProvider =
    StateNotifierProvider<StreakNotifier, StreakState>((ref) {
  return StreakNotifier(ref.watch(localDatasourceProvider));
});

// =============================================================
// Total Steps Provider
// =============================================================

class TotalStepsNotifier extends StateNotifier<int> {
  final GameRepository _gameRepo;

  TotalStepsNotifier(this._gameRepo) : super(0);

  /// snapshot 更新 + 総歩数再計算
  ///
  /// [date] はその歩数の日付（yyyy-MM-dd）。省略すると今日。
  Future<void> update(int todaySteps, {String? date}) async {
    await _gameRepo.updateStepSnapshot(todaySteps, date: date);
    state = _gameRepo.loadTotalSteps(_gameRepo.todaySnapshotSteps());
  }

  /// 読み込みのみ (snapshot 更新なし)
  void refresh(int todaySteps) {
    state = _gameRepo.loadTotalSteps(todaySteps);
  }

  /// 保存済みの値（累計＋今日のスナップショット）から表示を更新する（取得失敗時など）
  void refreshFromSaved() {
    state = _gameRepo.loadTotalSteps(_gameRepo.todaySnapshotSteps());
  }
}

final totalStepsProvider =
    StateNotifierProvider<TotalStepsNotifier, int>((ref) {
  return TotalStepsNotifier(ref.watch(gameRepositoryProvider));
});

// =============================================================
// Reward Status Provider
// =============================================================

final rewardStatusListProvider = Provider<List<RewardStatus>>((ref) {
  final stepAsync = ref.watch(stepProvider);
  final rewardState = ref.watch(rewardStateProvider);

  return stepAsync.when(
    data: (stepState) => stepState.loadFailed
        ? []
        : RewardService.getAllRewardStatuses(stepState.steps, rewardState),
    loading: () => [],
    error: (_, _) => [],
  );
});

// =============================================================
// Dialogue Context Provider
// =============================================================

final dialogueContextProvider = Provider<DialogueContext>((ref) {
  final rewardStatuses = ref.watch(rewardStatusListProvider);
  final streak = ref.watch(streakProvider);

  // 受取可能報酬があれば最優先
  final hasAvailable =
      rewardStatuses.any((rs) => rs.status == RewardStatusType.available);
  if (hasAvailable) return DialogueContext.rewardAvailable;

  // 連続達成中 (2日以上)
  if (streak.currentStreak >= 2) return DialogueContext.onStreak;

  return DialogueContext.normal;
});

// =============================================================
// Game Actions
// =============================================================

final gameActionsProvider = Provider<GameActions>((ref) {
  return GameActions(ref);
});

/// 歩数の同期の入口（アプリ全体で1つ。Phase 1a 手順5）
final stepSyncCoordinatorProvider = Provider<StepSyncCoordinator>((ref) {
  return StepSyncCoordinator(
    run: (reason) => ref.read(gameActionsProvider)._runSync(reason),
  );
});

/// ホーム画面に返す同期の結果
class HomeSyncResult {
  /// 変身の期限が切れて元の姿に戻った
  final bool formExpired;

  /// 今回付与した連続ボーナス
  final List<StreakBonus> bonuses;

  /// 同期を省略した（復帰から30秒以内など）
  final bool skipped;

  const HomeSyncResult({
    this.formExpired = false,
    this.bonuses = const [],
    this.skipped = false,
  });
}

class GameActions {
  final Ref _ref;

  GameActions(this._ref);

  GameRepository get _gameRepo => _ref.read(gameRepositoryProvider);

  Future<bool> claimReward(String foodId) async {
    var stepState = await _ref.read(stepProvider.future);
    if (stepState.date != _today()) {
      // 前日の歩数のまま日付が変わっていた（K1）→ 同期してから判定する
      await sync(SyncReason.manual);
      stepState = await _ref.read(stepProvider.future);
    }
    if (stepState.loadFailed) return false;
    final result = await _gameRepo.claimReward(foodId, stepState.steps);

    if (result.success) {
      _ref.read(rewardStateProvider.notifier).refresh();
      _ref.read(inventoryProvider.notifier).refresh();
    }

    return result.success;
  }

  /// ペットの名前を変える（何度でも・無料）。保存した名前を返す。
  Future<String> renamePet(String input) async {
    final name = await _gameRepo.renamePet(input);
    _ref.read(petProvider.notifier).refresh();
    return name;
  }

  /// 餌やり — 成功時に emotion も happy にする
  Future<bool> feedPet(String foodId) async {
    final result = await _gameRepo.feedPet(foodId);

    if (result.success) {
      _ref.read(petProvider.notifier).refresh();
      _ref.read(inventoryProvider.notifier).refresh();
      await _ref.read(emotionProvider.notifier).onFed();
    }

    return result.success;
  }

  static String _today() => StepSyncCoordinator.dateString(AppClock.now());

  /// 歩数・連続記録・報酬などをまとめて同期する（起動・復帰・手動の共通の入口）。
  ///
  /// 実行中に呼ばれた場合は、実行中の同期の結果を待つ（同時に2回実行しない）。
  Future<HomeSyncResult> sync(SyncReason reason) async {
    final outcome = await _ref.read(stepSyncCoordinatorProvider).sync(reason);
    final payload = outcome.payload;
    if (outcome.skipped || payload is! HomeSyncResult) {
      return const HomeSyncResult(skipped: true);
    }
    return payload;
  }

  /// 同期の本体。[StepSyncCoordinator] からだけ呼ぶ。
  Future<SyncOutcome> _runSync(SyncReason reason) async {
    final formExpired = await refreshPetForm();

    // 起動・復帰では権限を確認し直す。手動（許可の直後・もう一度確認）は今の状態を使う
    if (reason != SyncReason.manual) {
      await _ref.read(healthPermissionProvider.notifier).check();
    }
    // Android は許可済み、iOS は要求済みなら取得を試みる（手順8）
    final granted = _ref.read(healthPermissionProvider).canReadSteps;

    var succeeded = false;
    var bonuses = const <StreakBonus>[];
    if (granted) {
      final stepState = await refreshSteps();
      succeeded = !stepState.loadFailed;
      if (succeeded) bonuses = await checkAndUpdateStreak();
    }

    // 日付が変わっていれば、報酬の受け取り状態は今日の分に切り替わる（K1）
    _ref.read(rewardStateProvider.notifier).refresh();
    _ref.read(emotionProvider.notifier).refresh();

    return SyncOutcome(
      skipped: false,
      succeeded: succeeded,
      date: _today(),
      payload: HomeSyncResult(formExpired: formExpired, bonuses: bonuses),
    );
  }

  /// 歩数を再取得し、スナップショットも更新する。
  ///
  /// 取得中に日付が変わった場合は、取得できた前日の歩数を前日分として記録してから、
  /// 今日の歩数を取り直す（前日の最後の歩数を取りこぼさないため）。
  Future<StepState> refreshSteps() async {
    var stepState = await _fetchAndApplySteps();
    if (stepState.date != _today()) {
      stepState = await _fetchAndApplySteps();
    }
    return stepState;
  }

  Future<StepState> _fetchAndApplySteps() async {
    _ref.invalidate(stepProvider);
    final stepState = await _ref.read(stepProvider.future);
    final total = _ref.read(totalStepsProvider.notifier);
    if (stepState.loadFailed) {
      // 取得に失敗した（R9）→ スナップショットは更新しない（前回取得できた値を残す）。
      // 累計の表示は、保存済みの値から出す。
      total.refreshFromSaved();
    } else {
      await total.update(stepState.steps, date: stepState.date);
    }
    return stepState;
  }

  /// 変身期限切れチェック。期限切れなら通常姿に戻す。
  /// 戻り値: 変身が解除されたかどうか。
  Future<bool> refreshPetForm() async {
    final expired = await _gameRepo.refreshPetFormIfExpired();
    if (expired) {
      _ref.read(petProvider.notifier).refresh();
    }
    return expired;
  }

  /// streak を更新し、ボーナスがあれば付与
  Future<List<StreakBonus>> checkAndUpdateStreak() async {
    final stepState = await _ref.read(stepProvider.future);
    // 前日の歩数で今日の連続記録を付けない（取得中に日付が変わった場合）
    if (stepState.loadFailed || stepState.date != _today()) return const [];
    final bonuses =
        await _ref.read(streakProvider.notifier).updateToday(stepState.steps);

    // ボーナス付与
    // 保存の順番（R3 の暫定対応）：受け取り済みにする → きのみを追加。
    // 間で強制終了しても二重には付与されない（きのみ1個を取りこぼす可能性は残る）。
    // 完全な対応は Phase 1b で行う。
    for (final bonus in bonuses) {
      await _ref.read(streakProvider.notifier).claimBonus(bonus);
      await _gameRepo.addFood('kinomi'); // きのみ1個
    }
    if (bonuses.isNotEmpty) {
      _ref.read(inventoryProvider.notifier).refresh();
    }

    return bonuses;
  }

  // =============================================================
  // Debug Actions
  // =============================================================

  Future<void> debugResetRewards() async {
    await _gameRepo.saveRewardState(DailyRewardState.today());
    _ref.read(rewardStateProvider.notifier).refresh();
  }

  Future<void> debugAddExp(int amount) async {
    await _gameRepo.addExp(amount);
    _ref.read(petProvider.notifier).refresh();
  }

  Future<void> debugAddAllFoods() async {
    for (final food in allFoods) {
      await _gameRepo.addFood(food.id);
    }
    _ref.read(inventoryProvider.notifier).refresh();
  }

  void debugSetEmotion(PetEmotion emotion) {
    _ref.read(emotionProvider.notifier).debugSetEmotion(emotion);
  }

  /// デバッグ: 変身状態にする
  Future<void> debugSetForm(PetForm form) async {
    final pet = _gameRepo.loadPet();
    final until =
        AppClock.now().add(const Duration(days: 3)).toIso8601String();
    final updated = pet.copyWith(form: form, formUntilDate: until);
    await _gameRepo.savePet(updated);
    _ref.read(petProvider.notifier).refresh();
  }

  /// デバッグ: 変身解除
  Future<void> debugClearForm() async {
    final pet = _gameRepo.loadPet();
    final cleared = pet.clearForm();
    await _gameRepo.savePet(cleared);
    _ref.read(petProvider.notifier).refresh();
  }

  // =============================================================
  // Data Reset
  // =============================================================

  /// 全ゲームデータを初期化し、全 provider をリフレッシュする。
  ///
  /// intro / onboarding / 広告bootstrap は datasource 側で保持される。
  Future<void> resetAllData() async {
    final datasource = _ref.read(localDatasourceProvider);
    await datasource.resetAll();

    // 全 provider を最新状態に更新
    _ref.read(petProvider.notifier).refresh();
    _ref.read(inventoryProvider.notifier).refresh();
    _ref.read(rewardStateProvider.notifier).refresh();
    _ref.read(streakProvider.notifier).refresh();
    _ref.read(emotionProvider.notifier).refresh();
    _ref.read(totalStepsProvider.notifier).refresh(0);
    _ref.invalidate(stepProvider);
  }
}
