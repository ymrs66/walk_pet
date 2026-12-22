import 'dart:math' as math;

import '../../core/app_foreground.dart';
import '../../core/clock.dart';
import '../../core/config/build_flags.dart';
import 'growth_providers.dart'
    show
        DevTools,
        dayPhaseOverrideProvider,
        restOverrideProvider,
        sleepClock,
        viewedPetIdProvider;
import 'attention_provider.dart';
import 'hint_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/datasources/local_datasource.dart';
import '../../data/datasources/health_datasource.dart';
import '../../data/repositories/health_repository.dart';
import '../../data/repositories/game_repository.dart';
import '../../data/repositories/save_repository.dart';
import '../../data/db/legacy_migrator.dart';
import '../../data/store/game_store.dart';
import '../../data/db/dev_sandbox.dart';
import '../../domain/island/island.dart';
import '../../domain/items/special_items.dart';
import '../../domain/pets/egg_care.dart';
import '../../domain/pets/growth.dart';
import '../../domain/pets/pet_care.dart';
import '../../domain/pets/appetite.dart';
import '../../domain/pets/personality.dart';
import '../../domain/pets/sleep.dart';
import '../../domain/pets/satiety.dart';
import '../../data/store/legacy_game_store.dart';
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

  OnboardingNotifier(this._gameRepo) : super(_gameRepo.isOnboardingCompleted());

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

final introShownProvider = StateNotifierProvider<IntroNotifier, bool>((ref) {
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

  HealthPermissionNotifier(
    this._healthRepo, {
    bool Function()? wasRequestedBefore,
  }) : _wasRequestedBefore = wasRequestedBefore ?? (() => false),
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

final healthPermissionProvider =
    StateNotifierProvider<HealthPermissionNotifier, HealthPermissionStatus>((
      ref,
    ) {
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
// ゲームの状態（Phase 1b：SQLite / 旧データの切り替え）
// =============================================================

/// ゲームデータの読み書きの入口。
///
/// 起動処理（main）が、SQLite で動く [DbGameStore] で上書きする。
/// 上書きしない場合（移行がまだ成功していないとき・ウィジェットのテスト）は、
/// 旧データ（SharedPreferences）で動く [LegacyGameStore]。
final gameStoreProvider = Provider<GameStore>((ref) {
  return LegacyGameStore(
    ref.watch(localDatasourceProvider),
    ref.watch(rewardedAdLimiterProvider),
    repository: ref.watch(gameRepositoryProvider),
  );
});

/// 画面に出すゲームの状態。保存先が書き込みの後に知らせる新しい状態に置き換わる
/// （古い版の状態では上書きされない。[DbGameStore]）。
class GameStateNotifier extends StateNotifier<GameSnapshot> {
  GameStateNotifier(this._store) : super(_store.snapshot) {
    _store.onChanged = (s) {
      if (mounted) state = s;
    };
  }

  final GameStore _store;

  @override
  void dispose() {
    _store.onChanged = null;
    super.dispose();
  }
}

final gameStateProvider =
    StateNotifierProvider<GameStateNotifier, GameSnapshot>((ref) {
      return GameStateNotifier(ref.watch(gameStoreProvider));
    });

final petProvider = Provider<Pet>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.pet)),
);

final inventoryProvider = Provider<List<InventoryItem>>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.inventory)),
);

final rewardStateProvider = Provider<DailyRewardState>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.rewardState)),
);

final streakProvider = Provider<StreakState>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.streak)),
);

/// これまでの合計歩数（表示用）
final totalStepsProvider = Provider<int>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.totalSteps)),
);

/// 動画広告で今日あと何回食材をもらえるか
final adRewardsRemainingProvider = Provider<int>((ref) {
  final used = ref.watch(gameStateProvider.select((s) => s.adRewardsToday));
  return math.max(0, RewardedAdLimiter.dailyLimit - used);
});

// =============================================================
// Emotion Provider — 最終餌やり時刻から判定
// =============================================================

class EmotionNotifier extends StateNotifier<PetEmotion> {
  final GameSnapshot Function() _snapshot;
  DateTime? _debugOverride;

  EmotionNotifier(this._snapshot) : super(_resolve(_snapshot()));

  static PetEmotion _resolve(GameSnapshot s) {
    final pet = s.growth;
    return EmotionService.resolve(
      s.lastFedAt,
      // たまご・旧データは、満腹度では決めない
      satiety: pet.satiety == null || pet.stage == GrowthStage.egg
          ? null
          : Satiety.now(pet, AppClock.now()),
    );
  }

  /// 餌やり時に呼ぶ → happy に遷移（最後に食べた時刻は、ごはんと同じ保存処理で記録済み）
  void onFed() {
    _debugOverride = null;
    state = PetEmotion.happy;
  }

  /// 時間経過による再判定
  void refresh() {
    if (_debugOverride != null) return; // デバッグ上書き中は更新しない
    state = _resolve(_snapshot());
  }

  /// デバッグ: 感情を直接設定
  void debugSetEmotion(PetEmotion emotion) {
    _debugOverride = AppClock.now();
    state = emotion;
  }
}

final emotionProvider = StateNotifierProvider<EmotionNotifier, PetEmotion>((
  ref,
) {
  final notifier = EmotionNotifier(() => ref.read(gameStateProvider));
  // パートナーを替えた・満腹度が変わったら、その子の状態で判定し直す（前の子の機嫌を残さない）
  ref.listen(
    gameStateProvider.select(
      (s) => (s.growth.id, s.growth.satiety, s.growth.satietyAt),
    ),
    (_, _) => notifier.refresh(),
  );
  return notifier;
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
  final hasAvailable = rewardStatuses.any(
    (rs) => rs.status == RewardStatusType.available,
  );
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

/// 開発メニュー：なでたときの性格を上書きする（null は種族のマスターデータ。開発用データのときだけ効く）
final devPersonalityProvider = StateProvider<Personality?>((ref) => null);

/// 上書きしている性格（開発用データでなければ、いつも null）
final devPersonalityActiveProvider = Provider<Personality?>(
  (ref) => BuildFlags.devTools && DevSandbox.active.value
      ? ref.watch(devPersonalityProvider)
      : null,
);

class GameActions {
  final Ref _ref;

  GameActions(this._ref);

  GameStore get _store => _ref.read(gameStoreProvider);
  HealthRepository get _health => _ref.read(healthRepositoryProvider);

  Future<bool> claimReward(String foodId) async {
    var stepState = await _ref.read(stepProvider.future);
    if (stepState.date != _today()) {
      // 前日の歩数のまま日付が変わっていた（K1）→ 同期してから判定する
      await sync(SyncReason.manual);
      stepState = await _ref.read(stepProvider.future);
    }
    if (stepState.loadFailed) return false;
    return _store.claimReward(foodId, stepState.steps, stepState.date);
  }

  /// ペットの名前を変える（何度でも・無料）。保存した名前を返す。
  /// [petId] が null ならパートナー。その子がいなければ何も変えず null
  Future<String?> renamePet(String input, {String? petId}) =>
      _store.rename(input, petId: petId);

  /// ごはんを出す。食べたら emotion も happy にする。おなかいっぱいなら断る（Phase 4o）。
  /// [petId]（Ver.2.1）：あげる子。null ならパートナー。いない・あげられない子なら、何も減らさない
  Future<FeedResult> offerFood(String foodId, {String? petId}) async {
    final r = await _store.offerFood(
      foodId,
      personality: _devEditable ? _ref.read(devPersonalityProvider) : null,
      petId: petId,
    );
    // うれしい顔（emotion）は、おさんぽ相棒の状態。ほかの子にあげたときは、その子の記録で決まる
    if (r.ok && (petId == null || petId == _store.snapshot.pet.id)) {
      _ref.read(emotionProvider.notifier).onFed();
      // 食べたら目をさます（開発メニューの固定もやめる）
      if (_devEditable) _ref.read(restOverrideProvider.notifier).state = null;
    }
    return r;
  }

  Future<bool> feedPet(String foodId) async => (await offerFood(foodId)).ok;

  static String _ymd(DateTime d) => StepSyncCoordinator.dateString(d);
  static String _today() => _ymd(AppClock.now());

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
    // 画面に出ていないときは、歩数の取得も成長・報酬・探索もしない（Phase 6-5）
    if (!AppForeground.now()) return _interrupted();
    final formExpired = await refreshPetForm();

    // 起動・復帰では権限を確認し直す。手動（許可の直後・もう一度確認）は今の状態を使う
    if (reason != SyncReason.manual) {
      await _ref.read(healthPermissionProvider.notifier).check();
    }
    // Android は許可済み、iOS は要求済みなら取得を試みる（手順8）
    final granted = _ref.read(healthPermissionProvider).canReadSteps;

    var succeeded = false;
    int? todaySteps;
    if (granted) {
      // 今日の歩数だけ。開かなかった日・確認しなかった分はさかのぼって取得しない（Phase 6-5）
      final stepState = await refreshSteps();
      succeeded = !stepState.loadFailed;
      if (succeeded) todaySteps = stepState.steps;
    } else if (AppForeground.now()) {
      // 開いたが読めなかった日として残す（「開かなかった日」と区別する）
      await _store.recordSteps(
        StepState(date: _today(), loadFailed: true),
        _health,
      );
    }
    if (!AppForeground.now()) return _interrupted(formExpired: formExpired);
    // おみやげの自動付与・連続記録（Phase 1c）。その日に確認できた歩数の記録から。
    // 取得に失敗した日は推測で付与しない
    final bonuses = await _store.settleWalks(
      todaySteps: todaySteps,
      date: _today(),
    );

    // 日付が変わっていれば、報酬の受け取り状態は今日の分に切り替わる（K1）
    await _store.reload();
    _ref.read(emotionProvider.notifier).refresh();

    return SyncOutcome(
      skipped: false,
      succeeded: succeeded,
      date: _today(),
      payload: HomeSyncResult(formExpired: formExpired, bonuses: bonuses),
    );
  }

  SyncOutcome _interrupted({bool formExpired = false}) => SyncOutcome(
    skipped: false,
    succeeded: false,
    interrupted: true,
    date: _today(),
    payload: HomeSyncResult(formExpired: formExpired),
  );

  /// 今日の歩数を取得し、台帳（旧データではスナップショット）に記録する。
  ///
  /// 取得のあいだに日付・タイムゾーンが変わったら、その結果は捨てて今日の分を取り直す。
  /// 裏へ回ったら記録せずに終わる（戻ってきたときにもう一度）。
  /// 返した値の [StepState.loadFailed] が false なら、今日の歩数として記録できている。
  Future<StepState> refreshSteps() async {
    for (var i = 0; ; i++) {
      final started = AppClock.now();
      bool sameDay() {
        final now = AppClock.now();
        return _ymd(now) == _ymd(started) &&
            now.timeZoneOffset == started.timeZoneOffset;
      }

      _ref.invalidate(stepProvider);
      final stepState = await _ref.read(stepProvider.future);
      // 取得に失敗した（R9）ときも記録する：前回取得できた値は残し、失敗した日として残す
      final confirmed = await _store.recordSteps(
        stepState,
        _health,
        stillValid: () => sameDay() && AppForeground.now(),
      );
      if (confirmed || stepState.loadFailed) return stepState;
      if (sameDay() || !AppForeground.now() || i >= 2) {
        return stepState.copyWith(loadFailed: true);
      }
    }
  }

  /// 変身期限切れチェック。期限切れなら通常姿に戻す。
  /// 戻り値: 変身が解除されたかどうか。
  Future<bool> refreshPetForm() => _store.expireFormIfNeeded();

  /// 前回の表示から届いたおみやげ（自動で付与した分）
  Future<Souvenirs> pendingSouvenirs() => _store.pendingSouvenirs();

  /// おみやげを表示済みにする
  Future<void> markSouvenirsSeen(int upTo) => _store.markSouvenirsSeen(upTo);

  /// streak を更新し、ボーナスがあれば付与（連続記録とボーナスとその食材は 1 回の保存）
  Future<List<StreakBonus>> checkAndUpdateStreak() async {
    final stepState = await _ref.read(stepProvider.future);
    // 前日の歩数で今日の連続記録を付けない（取得中に日付が変わった場合）
    if (stepState.loadFailed || stepState.date != _today()) return const [];
    return _store.updateStreak(stepState.steps, stepState.date);
  }

  // =============================================================
  // 新しい育成（Phase 2a・2b）
  // =============================================================

  Future<bool> chooseBranch(String petId, String branch) =>
      _store.chooseBranch(petId, branch);

  Future<void> markEvolutionSeen(String petId) =>
      _store.markEvolutionSeen(petId);

  /// ふれあい。なかよし度が増えたら true（1 日の上限の後はリアクションだけ）
  Future<bool> touchPet() => _store.touchPet();

  /// なでる（Phase 4e）。[petId] が null ならパートナー。
  /// 開発用データのときだけ、開発メニューで選んだ性格で反応させられる
  /// 画面で寝ていたら、起こす反応になる（[shownAsleep]。Phase 4o）
  Future<PatOutcome?> pat([String? petId, bool shownAsleep = false]) async {
    // 開発メニューの「眠りの固定」はパートナーだけ（ID を渡しても、パートナーなら同じ）
    final partner = petId == null || petId == _store.snapshot.pet.id;
    final rest = _devEditable && partner
        ? _ref.read(restOverrideProvider)
        : null;
    final o = await _store.pat(
      petId,
      personality: _devEditable ? _ref.read(devPersonalityProvider) : null,
      shownAsleep: shownAsleep,
      clock: sleepClock(AppClock.now(), _ref.read(dayPhaseOverrideProvider)),
      rest: rest,
    );
    // 開発メニューで「睡眠中」に固定していても、起きたら固定をやめる
    if (rest == PetRest.sleeping &&
        o != null &&
        o.reaction != PatReaction.asleep) {
      _ref.read(restOverrideProvider.notifier).state = null;
    }
    return o;
  }

  /// たまごをあたためる（Ver.2.1。1 匹 1 日 1 回）
  Future<WarmOutcome> warmEgg(String petId) => _store.warmEgg(petId);

  /// 目をさます（ごほうび・おみやげを受け取ったとき）
  Future<void> wakePet(String petId) async {
    if (_devEditable) _ref.read(restOverrideProvider.notifier).state = null;
    await _store.wakePet(petId);
  }

  /// すぐに眠れる・食べられる状態にする（開発用データのときだけ）
  Future<void> devRest() async {
    if (_devEditable) await _store.debugRest();
  }

  /// 機嫌をもどす（開発用データのときだけ）
  Future<void> devCalmPet([String? petId]) async {
    if (_devEditable) await _store.debugCalmPet(petId);
  }

  /// パートナーの交代・新しいたまごの前に歩数を読む。
  /// 読めなかった（取得の失敗）ときだけ false。歩数を使っていないときは数える歩数がないので true。
  /// false のまま替えると、まだ読めていない歩数は次の同期で新しいパートナーに入る。
  Future<bool> syncBeforePartnerChange() async {
    final outcome = await _ref
        .read(stepSyncCoordinatorProvider)
        .sync(SyncReason.manual);
    if (!_ref.read(healthPermissionProvider).canReadSteps) return true;
    return outcome.succeeded;
  }

  /// 新しいたまごを迎える。先に同期して、ここまでの歩数を今のパートナーに入れてから
  /// （歩数が複数のペットに入らないように）
  Future<String?> adoptEgg(String speciesId, String name) async {
    await sync(SyncReason.manual);
    return _store.adoptEgg(
      speciesId,
      name,
      includeCandidates: DevTools.showCandidates,
    );
  }

  /// パートナーを替える。先に同期して、ここまでの歩数を今のパートナーに入れてから
  Future<bool> setPartner(String petId) async {
    await sync(SyncReason.manual);
    return _store.setPartner(petId);
  }

  /// 島で暮らしてもらう・お迎えする（Phase 4n）。できたら null
  Future<PetCareBlock?> sendToIsland(String petId) =>
      _store.sendToIsland(petId);

  Future<PetCareBlock?> welcomeBack(String petId) => _store.welcomeBack(petId);

  Future<List<StepDayRecord>> stepDays(String from, String to) =>
      _store.stepDays(from, to);

  /// 開発メニュー：育成を変える操作は、デバッグビルドで開発用データのときだけ
  /// （ふだんのデータ・ヘルスケアには触れない）
  bool get _devEditable => BuildFlags.devTools && DevSandbox.active.value;

  Future<void> devAddEnergy(int amount) async {
    if (_devEditable) await _store.debugAddEnergy(amount);
  }

  Future<void> devSetGrowth(GrowthStage stage, String? branch) async {
    if (_devEditable) await _store.debugSetGrowth(stage, branch);
  }

  /// ごはんの演出を見るための食材（開発用データのときだけ）
  Future<void> devAddFood(String foodId) async {
    if (_devEditable) await _store.debugAddFood(foodId);
  }

  Future<void> devSetAffinity(int affinity) async {
    if (_devEditable) await _store.debugSetAffinity(affinity);
  }

  Future<void> devSetSpecies(String speciesId) async {
    if (_devEditable) await _store.debugSetSpecies(speciesId);
  }

  /// 島：新しく開いたエリアの演出を見せた
  Future<void> markIslandSeen() => _store.markIslandSeen();

  /// 島（開発用データのときだけ）：探索ポイントを足す・エリアを開く・最初に戻す
  Future<void> devAddIslandPoints(int n) async {
    if (_devEditable) await _store.debugAddIslandPoints(n);
  }

  Future<void> devUnlockArea(String? areaId) async {
    if (_devEditable) await _store.debugUnlockArea(areaId);
  }

  Future<void> devResetIsland() async {
    if (_devEditable) await _store.debugResetIsland();
  }

  // =============================================================
  // 特殊アイテム（Phase 4d）
  // =============================================================

  /// 特殊アイテムを使う。歩数・探索に効く物は、先に同期して「ここまでの歩数」を効果なしで反映してから
  /// 始める（使う前の歩数には効かない）。今日の歩数を確認できなかった（未許可・取得の失敗）ときは、
  /// あしたの歩数から効く（安全側）。開発用データでは仮想の歩数で確かめるため、今日から効かせる
  Future<ItemUseResult> useSpecialItem(String itemId) async {
    final item = SpecialItems.byId(itemId);
    if (item == null) return const ItemUseResult(ItemUseStatus.none);
    var confirmed = true;
    if (!item.effect.instant) {
      final outcome = await _ref
          .read(stepSyncCoordinatorProvider)
          .sync(SyncReason.manual);
      confirmed =
          _devEditable ||
          (_ref.read(healthPermissionProvider).canReadSteps &&
              outcome.succeeded);
    }
    return _store.useSpecialItem(itemId, stepsConfirmed: confirmed);
  }

  /// 終わった効果を知らせた
  Future<void> markBoostEndsSeen() => _store.markBoostEndsSeen();

  /// 達成記録のお知らせを見た（Phase 4f）
  Future<void> markAchievementsSeen() => _store.markAchievementsSeen();

  /// 思い出の品の演出・お知らせを見せた（Ver.2.1）
  Future<void> markCollectionSeen(Iterable<String> keys) =>
      _store.markCollectionSeen(keys);

  /// 開発用データのときだけ：達成記録を消して、いまのデータで認定し直す
  Future<void> devResetAchievements() async {
    if (_devEditable) await _store.debugResetAchievements();
  }

  Future<void> devSetSatiety(int value, {String? petId}) async {
    if (_devEditable) await _store.debugSetSatiety(value, petId: petId);
  }

  Future<void> devPassTime(Duration d) async {
    if (_devEditable) await _store.debugPassTime(d);
  }

  Future<void> devSetBestStreak(int days) async {
    if (_devEditable) await _store.debugSetBestStreak(days);
  }

  /// 開発用データのときだけ：特殊アイテムを足す・仮想の歩数（歩いた扱い）・効果を終わらせる
  Future<void> devAddSpecialItem(String id, int n) async {
    if (_devEditable) await _store.debugAddSpecialItem(id, n);
  }

  Future<void> devWalk(int steps) async {
    if (_devEditable) await _store.debugWalk(steps);
  }

  Future<void> devEndBoosts() async {
    if (_devEditable) await _store.debugEndBoosts();
  }

  /// 発見のお知らせを出した（Phase 6-3d）
  Future<void> markFindsNotified({
    Iterable<(String, int)> finds = const [],
    Iterable<String> areas = const [],
  }) => _store.markFindsNotified(finds: finds, areas: areas);

  /// 「最高の相棒」の演出を見せた（Phase 6-3c）
  Future<void> markBondMaxSeen(List<String> petIds) =>
      _store.markBondMaxSeen(petIds);

  /// 島のできごとをまとめて受け取る。DB の中で 1 回だけ付与する（連打しても二重にならない）
  Future<IslandClaim> claimIslandFinds() => _store.claimIslandFinds();

  /// 探索素材を使う（たべもの：パートナーと食べる／おくりもの：選んだ子へ）
  Future<IslandUseResult?> useIslandItem(String itemId, String petId) =>
      _store.useIslandItem(itemId, petId);

  /// 島の住人をなでる
  Future<bool> touchResident(String petId) => _store.touchResident(petId);

  /// 島（開発用データのときだけ）：探索の結果を作る・素材を足す・住人を足す
  Future<int> devExploreDays(
    int days,
    int steps, {
    bool events = false,
    bool gifts = false,
    bool always = false,
  }) async => _devEditable
      ? await _store.debugExploreDays(
          days,
          steps,
          events: events,
          gifts: gifts,
          always: always,
        )
      : 0;

  Future<void> devAddIslandItem(String id, int n) async {
    if (_devEditable) await _store.debugAddIslandItem(id, n);
  }

  Future<void> devClearIslandFinds() async {
    if (_devEditable) await _store.debugClearIslandFinds();
  }

  Future<void> devAddResident(String speciesId) async {
    if (_devEditable) await _store.debugAddResident(speciesId);
  }

  // =============================================================
  // Debug Actions
  // =============================================================

  Future<void> debugResetRewards() => _store.debugResetTodayRewards();

  Future<void> debugAddExp(int amount) => _store.debugAddExp(amount);

  Future<void> debugAddAllFoods() async {
    for (final food in allFoods) {
      await _store.debugAddFood(food.id);
    }
  }

  void debugSetEmotion(PetEmotion emotion) {
    _ref.read(emotionProvider.notifier).debugSetEmotion(emotion);
  }

  /// デバッグ: 変身状態にする
  Future<void> debugSetForm(PetForm form) => _store.debugSetForm(form);

  /// デバッグ: 変身解除
  Future<void> debugClearForm() => _store.debugClearForm();

  // =============================================================
  // Data Reset
  // =============================================================

  /// 全ゲームデータを初期化する。
  ///
  /// - 保存先（SQLite / 旧データ）のゲームデータと歩数を初期状態に戻す。
  /// - 旧データ（SharedPreferences）のゲームデータ・控え・退避と、健康データのキーも消す
  ///   （リセットした後に、旧データから元の状態に戻ることがないように）。
  /// - intro / onboarding / 広告bootstrap・広告の回数は残す。
  Future<void> resetAllData() async {
    await _store.resetGameData();
    final datasource = _ref.read(localDatasourceProvider);
    await datasource.resetAll();
    await LegacyHealthKeys.erase(datasource.prefs);
    await _ref.read(hintsProvider.notifier).reset();
    await _ref.read(attentionProvider.notifier).reset();
    _ref.read(viewedPetIdProvider.notifier).state = null;
    _ref.read(emotionProvider.notifier).refresh();
    _ref.invalidate(stepProvider);
  }

  /// 健康データ（日別の歩数・合計歩数の記録）だけを削除する。ペットなどは残る。
  Future<void> eraseHealthData() async {
    await _store.eraseHealthData();
    await LegacyHealthKeys.erase(_ref.read(localDatasourceProvider).prefs);
  }
}
