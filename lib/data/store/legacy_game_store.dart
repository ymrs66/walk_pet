import '../../core/clock.dart';
import '../../domain/services/rewarded_ad_limiter.dart';
import '../../domain/services/streak_service.dart';
import '../datasources/local_datasource.dart';
import '../db/legacy_migrator.dart';
import '../models/daily_reward_state.dart';
import '../models/pet.dart';
import '../models/step_state.dart';
import '../repositories/game_repository.dart';
import '../repositories/health_repository.dart';
import 'game_store.dart';

/// 旧データ（SharedPreferences）で動く [GameStore]。
///
/// **SQLite への移行がまだ成功していないときだけ**使う（移行に失敗した・未移行で DB が読めない）。
/// 動きは Phase 1a と同じ（複数のキーへの保存。トランザクションはない）。次回の起動で移行をやり直す。
class LegacyGameStore extends GameStore {
  LegacyGameStore(this._ds, this._limiter, {GameRepository? repository})
    : _repo = repository ?? GameRepository(_ds) {
    _snapshot = _read();
  }

  final LocalDatasource _ds;
  final RewardedAdLimiter _limiter;
  final GameRepository _repo;
  late GameSnapshot _snapshot;
  int _revision = 0;

  /// この起動中に報酬を渡した広告の視聴（同じ視聴の二重付与を防ぐ）
  final Set<String> _grantedSessions = {};

  @override
  GameSnapshot get snapshot => _snapshot;

  @override
  bool get usesDatabase => false;

  GameSnapshot _read() => GameSnapshot(
    pet: _repo.loadPet(),
    lastFedAt: _ds.loadLastFedAt(),
    inventory: _repo.loadInventory(),
    rewardState: _todayRewardState(),
    streak: _ds.loadStreak(),
    totalSteps: _repo.loadTotalSteps(_repo.todaySnapshotSteps()),
    adRewardsToday: _limiter.watchedToday(),
    revision: _revision,
  );

  /// 保存されている受け取り状態が前の日のものなら、今日の空の状態として見せる（Phase 1a と同じ）
  DailyRewardState _todayRewardState() {
    final s = _repo.loadRewardState();
    return s.isToday ? s : DailyRewardState.today();
  }

  void _publish() {
    _revision++;
    _snapshot = _read();
    onChanged?.call(_snapshot);
  }

  @override
  Future<void> reload() async => _publish();

  @override
  Future<bool> expireFormIfNeeded() async {
    final expired = await _repo.refreshPetFormIfExpired();
    if (expired) _publish();
    return expired;
  }

  @override
  Future<bool> feed(String foodId) async {
    final r = await _repo.feedPet(foodId);
    if (r.success) {
      await _ds.saveLastFedAt(AppClock.now());
      _publish();
    }
    return r.success;
  }

  @override
  Future<bool> claimReward(String foodId, int steps, String stepsDate) async {
    final r = await _repo.claimReward(foodId, steps);
    if (r.success) _publish();
    return r.success;
  }

  @override
  Future<String> rename(String input) async {
    final name = await _repo.renamePet(input);
    _publish();
    return name;
  }

  @override
  Future<void> recordSteps(StepState steps, HealthRepository health) async {
    // 取得に失敗した（R9）→ スナップショットは更新しない（前回取得できた値を残す）
    if (!steps.loadFailed) {
      await _repo.updateStepSnapshot(steps.steps, date: steps.date);
    }
    _publish();
  }

  /// 旧データには日別の記録がないため、取り直しはしない
  @override
  Future<void> backfillSteps(HealthRepository health) async {}

  @override
  Future<List<StreakBonus>> updateStreak(int todaySteps, String date) async {
    final current = _ds.loadStreak();
    final updated = StreakService.updateStreak(current, todaySteps, date);
    if (updated.lastSuccessDate != current.lastSuccessDate ||
        updated.currentStreak != current.currentStreak) {
      await _ds.saveStreak(updated);
    }
    final bonuses = StreakService.checkBonus(updated).bonuses;
    // 保存の順番（R3 の暫定対応）：受け取り済みにする → きのみを追加
    var state = updated;
    for (final bonus in bonuses) {
      state = StreakService.claimBonus(state, bonus);
      await _ds.saveStreak(state);
      await _repo.addFood('kinomi');
    }
    _publish();
    return bonuses;
  }

  @override
  Future<AdGrantResult> grantAdReward({
    required String sessionId,
    required String foodId,
  }) async {
    if (_grantedSessions.contains(sessionId)) return AdGrantResult.duplicate;
    _grantedSessions.add(sessionId);
    // 食材を渡してから回数を数える（渡せなかったときは回数を減らさない）
    await _repo.addFood(foodId);
    await _limiter.recordRewardGranted();
    _publish();
    return AdGrantResult.granted;
  }

  @override
  Future<void> resetGameData() async {
    await _ds.resetAll();
    await LegacyHealthKeys.erase(_ds.prefs);
    _publish();
  }

  @override
  Future<void> eraseHealthData() async {
    await LegacyHealthKeys.erase(_ds.prefs);
    _publish();
  }

  @override
  Future<void> debugAddExp(int amount) async {
    await _repo.addExp(amount);
    _publish();
  }

  @override
  Future<void> debugAddFood(String foodId) async {
    await _repo.addFood(foodId);
    _publish();
  }

  @override
  Future<void> debugSetForm(PetForm form) async {
    final until = AppClock.now().add(const Duration(days: 3)).toIso8601String();
    await _repo.savePet(
      _repo.loadPet().copyWith(form: form, formUntilDate: until),
    );
    _publish();
  }

  @override
  Future<void> debugClearForm() async {
    await _repo.savePet(_repo.loadPet().clearForm());
    _publish();
  }

  @override
  Future<void> debugResetTodayRewards() async {
    await _repo.saveRewardState(DailyRewardState.today());
    _publish();
  }
}
