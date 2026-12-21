import '../../core/clock.dart';
import '../../domain/services/ad_policy.dart';
import '../../domain/services/rewarded_ad_limiter.dart';
import '../../domain/services/streak_service.dart';
import '../datasources/local_datasource.dart';
import '../db/game_database.dart';
import '../db/legacy_migrator.dart';
import '../models/daily_reward_state.dart';
import '../models/food.dart';
import '../models/pet.dart';
import '../models/step_state.dart';
import '../repositories/game_repository.dart';
import '../repositories/health_repository.dart';
import 'game_store.dart';

/// 旧データ（SharedPreferences）で動く [GameStore]。
///
/// **SQLite への移行がまだ成功していないときだけ**使う（移行に失敗した・未移行で DB が読めない）。
/// 動きは Phase 1a と同じ（複数のキーへの保存。トランザクションはない）。次回の起動で移行をやり直す。
///
/// [storesStepHistory] が false のとき（アプリの通常の起動で旧データのまま動く場合）は、
/// **新しい歩数を SharedPreferences に保存しない**（バックアップの対象になるため）。
/// 今日の歩数はメモリの中だけで表示に使い、保存済みの旧データの値は移行のために触らない。
/// true は Phase 1a と同じ保存（テストで Phase 1a の動作を確かめるため）。
class LegacyGameStore extends GameStore {
  LegacyGameStore(
    this._ds,
    this._limiter, {
    GameRepository? repository,
    this.storesStepHistory = true,
  }) : _repo = repository ?? GameRepository(_ds) {
    _snapshot = _read();
  }

  final bool storesStepHistory;

  /// [storesStepHistory] が false のときの今日の歩数（保存しない）
  ({String date, int steps})? _memoryToday;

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
    totalSteps: _repo.loadTotalSteps(_todaySteps()),
    adRewardsToday: _limiter.watchedToday(),
    revision: _revision,
  );

  int _todaySteps() {
    final saved = _repo.todaySnapshotSteps();
    final m = _memoryToday;
    if (storesStepHistory || m == null) return saved;
    if (m.date != GameDatabase.dateString(AppClock.now())) return saved;
    return m.steps > saved ? m.steps : saved;
  }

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
  Future<String?> rename(String input, {String? petId}) async {
    // 旧データのペットは 1 匹だけ。ほかの子を指定されたら何もしない
    if (petId != null && petId != snapshot.pet.id) return null;
    final name = await _repo.renamePet(input);
    _publish();
    return name;
  }

  @override
  Future<bool> recordSteps(
    StepState steps,
    HealthRepository health, {
    bool Function()? stillValid,
  }) async {
    final valid =
        !steps.loadFailed &&
        steps.date == GameDatabase.dateString(AppClock.now()) &&
        (stillValid?.call() ?? true);
    // 取得に失敗した（R9）・古くなった結果 → スナップショットは更新しない（前回取得できた値を残す）
    if (valid) {
      if (storesStepHistory) {
        await _repo.updateStepSnapshot(steps.steps, date: steps.date);
      } else {
        _memoryToday = (date: steps.date, steps: steps.steps);
      }
    }
    _publish();
    return valid;
  }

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

  /// 旧データ：表示していないおみやげ（この起動の間だけ）
  final Map<String, int> _souvenirs = {};
  int _souvenirBonuses = 0;
  int _souvenirSeq = 0;

  /// 旧データには日別の記録がないため、今日の歩数で今日の分だけ自動で受け取る
  @override
  Future<List<StreakBonus>> settleWalks({
    required int? todaySteps,
    required String date,
  }) async {
    if (todaySteps == null || date != GameDatabase.dateString(AppClock.now())) {
      return const [];
    }
    // 連続記録（Phase 1a と同じ）→ 今日のおみやげの順
    final bonuses = await updateStreak(todaySteps, date);
    for (final _ in bonuses) {
      _souvenirs.update('kinomi', (n) => n + 1, ifAbsent: () => 1);
      _souvenirBonuses++;
      _souvenirSeq++;
    }
    for (final food in allFoods) {
      if (todaySteps < food.requiredSteps) continue;
      final r = await _repo.claimReward(food.id, todaySteps);
      if (!r.success) continue;
      _souvenirs.update(food.id, (n) => n + 1, ifAbsent: () => 1);
      _souvenirSeq++;
    }
    _publish();
    return bonuses;
  }

  @override
  Future<Souvenirs> pendingSouvenirs() async => Souvenirs(
    items: Map.of(_souvenirs),
    days: _souvenirs.isEmpty ? 0 : 1,
    streakBonuses: _souvenirBonuses,
    upTo: _souvenirSeq,
  );

  @override
  Future<void> markSouvenirsSeen(int upTo) async {
    if (upTo < _souvenirSeq) return; // 表示の後に届いた分は残す
    _souvenirs.clear();
    _souvenirBonuses = 0;
  }

  @override
  Future<AdGrantResult> grantAdReward({
    required String sessionId,
    required String foodId,
    String placement = 'inventory',
  }) async {
    if (_grantedSessions.contains(sessionId)) return AdGrantResult.duplicate;
    _grantedSessions.add(sessionId);
    // 食材を渡してから回数を数える（渡せなかったときは回数を減らさない）
    await _repo.addFood(foodId);
    await _limiter.recordRewardGranted();
    _publish();
    return AdGrantResult.granted;
  }

  /// 旧データのモードでは全画面の広告の履歴はメモリだけ（インタースティシャルは出さない）
  DateTime? _lastFullScreenAt;

  @override
  Future<void> recordAdEvent({
    String? sessionId,
    required String format,
    required String placement,
    required String event,
  }) async {
    if (event == 'shown' || event == 'dismissed') {
      _lastFullScreenAt = AppClock.now();
    }
  }

  @override
  Future<AdHistoryStats> adHistoryStats() async =>
      AdHistoryStats(lastFullScreenAt: _lastFullScreenAt);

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
