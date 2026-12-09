import '../../core/clock.dart';
import 'dart:math';

import '../datasources/local_datasource.dart';
import '../models/pet.dart';
import '../models/inventory_item.dart';
import '../models/daily_reward_state.dart';
import '../models/food.dart';

/// ランダム変身の候補
const _transformableForms = [
  PetForm.fairy,
  PetForm.werewolf,
  PetForm.dwarf,
];

/// ゲームデータ操作リポジトリ
class GameRepository {
  final LocalDatasource _datasource;
  final Random _random;

  GameRepository(this._datasource, {Random? random})
      : _random = random ?? Random();

  // --- Pet ---

  Pet loadPet() => _datasource.loadPet();

  Future<void> savePet(Pet pet) => _datasource.savePet(pet);

  /// EXPを加算してStageを自動更新
  Future<Pet> addExp(int expAmount) async {
    final pet = loadPet();
    final updated = pet.copyWith(exp: pet.exp + expAmount);
    await savePet(updated);
    return updated;
  }

  /// 変身期限切れチェック。期限切れなら通常姿に戻す。
  /// 戻り値: 変身が解除されたかどうか。
  Future<bool> refreshPetFormIfExpired() async {
    final pet = loadPet();
    if (!pet.isTransformed) return false;
    if (!pet.isFormExpired) return false;

    // 期限切れ → 通常姿に戻す
    final updated = pet.clearForm();
    await savePet(updated);
    return true;
  }

  // --- Inventory ---

  List<InventoryItem> loadInventory() => _datasource.loadInventory();

  Future<void> saveInventory(List<InventoryItem> items) =>
      _datasource.saveInventory(items);

  /// 食材を1つ追加
  Future<List<InventoryItem>> addFood(String foodId) async {
    final items = loadInventory();
    final index = items.indexWhere((item) => item.foodId == foodId);
    List<InventoryItem> updated;
    if (index >= 0) {
      updated = List.of(items);
      updated[index] = items[index].copyWith(count: items[index].count + 1);
    } else {
      updated = [...items, InventoryItem(foodId: foodId, count: 1)];
    }
    await saveInventory(updated);
    return updated;
  }

  /// 食材を1つ消費。成功時はtrue、在庫不足はfalse。
  Future<({List<InventoryItem> inventory, bool success})> consumeFood(
      String foodId) async {
    final items = loadInventory();
    final index = items.indexWhere((item) => item.foodId == foodId);
    if (index < 0 || items[index].count <= 0) {
      return (inventory: items, success: false);
    }
    final updated = List.of(items);
    final newCount = items[index].count - 1;
    if (newCount <= 0) {
      updated.removeAt(index);
    } else {
      updated[index] = items[index].copyWith(count: newCount);
    }
    await saveInventory(updated);
    return (inventory: updated, success: true);
  }

  // --- DailyRewardState ---

  DailyRewardState loadRewardState() => _datasource.loadRewardState();

  Future<void> saveRewardState(DailyRewardState state) =>
      _datasource.saveRewardState(state);

  /// 報酬を受け取る。未受取かつ歩数条件を満たしている場合のみ成功。
  Future<({DailyRewardState rewardState, List<InventoryItem> inventory, bool success})>
      claimReward(String foodId, int currentSteps) async {
    final food = findFoodById(foodId);
    if (food == null) {
      return (
        rewardState: loadRewardState(),
        inventory: loadInventory(),
        success: false,
      );
    }

    final rewardState = loadRewardState();

    // 既に受け取り済み
    if (rewardState.hasClaimed(foodId)) {
      return (
        rewardState: rewardState,
        inventory: loadInventory(),
        success: false,
      );
    }

    // 歩数条件を満たしていない
    if (currentSteps < food.requiredSteps) {
      return (
        rewardState: rewardState,
        inventory: loadInventory(),
        success: false,
      );
    }

    // 報酬を受け取り
    final updatedRewardState = rewardState.claim(foodId);
    await saveRewardState(updatedRewardState);
    final updatedInventory = await addFood(foodId);

    return (
      rewardState: updatedRewardState,
      inventory: updatedInventory,
      success: true,
    );
  }

  /// 餌やり: 食材消費 + 食材種別に応じた効果
  Future<({Pet pet, List<InventoryItem> inventory, bool success})> feedPet(
      String foodId) async {
    final food = findFoodById(foodId);
    if (food == null) {
      return (pet: loadPet(), inventory: loadInventory(), success: false);
    }

    final consumeResult = await consumeFood(foodId);
    if (!consumeResult.success) {
      return (
        pet: loadPet(),
        inventory: consumeResult.inventory,
        success: false,
      );
    }

    Pet updatedPet;

    switch (food.kind) {
      case FoodKind.normal:
        // 通常食材: EXP加算 + Stage自動更新（従来通り）
        updatedPet = await addExp(food.expValue);

        // 変身中に通常食材を食べたら変身期限をリフレッシュ（現在から3日後）
        if (updatedPet.isTransformed) {
          final extendedUntil =
              AppClock.now().add(const Duration(days: 3)).toIso8601String();
          updatedPet = updatedPet.copyWith(formUntilDate: extendedUntil);
          await savePet(updatedPet);
        }
        break;

      case FoodKind.transformRandom:
        // ランダム変身: EXPは加算しない
        final selectedForm =
            _transformableForms[_random.nextInt(_transformableForms.length)];
        final until =
            AppClock.now().add(const Duration(days: 3)).toIso8601String();
        final currentPet = loadPet();
        updatedPet = currentPet.copyWith(
          form: selectedForm,
          formUntilDate: until,
        );
        await savePet(updatedPet);
        break;

      case FoodKind.transformFixed:
        // 確定変身: targetForm が指定されている場合のみ
        if (food.targetForm == null) {
          return (
            pet: loadPet(),
            inventory: consumeResult.inventory,
            success: false,
          );
        }
        final until =
            AppClock.now().add(const Duration(days: 3)).toIso8601String();
        final currentPet = loadPet();
        updatedPet = currentPet.copyWith(
          form: food.targetForm,
          formUntilDate: until,
        );
        await savePet(updatedPet);
        break;
    }

    return (
      pet: updatedPet,
      inventory: consumeResult.inventory,
      success: true,
    );
  }

  // --- Onboarding ---

  bool isOnboardingCompleted() => _datasource.isOnboardingCompleted();

  Future<void> setOnboardingCompleted(bool completed) =>
      _datasource.setOnboardingCompleted(completed);

  // --- Step Snapshot (総歩数) ---

  /// 現在の日次スナップショットを更新し、日付が変わっていれば前日分を total に加算。
  ///
  /// [todaySteps] は HealthKit から取得した今日の歩数。
  /// 戻り値は更新後の総歩数。
  Future<int> updateStepSnapshot(int todaySteps) async {
    final today = _todayString();
    final savedDate = _datasource.loadSnapshotDate();
    var lifetime = _datasource.loadLifetimeSteps();

    if (savedDate != null && savedDate != today) {
      // 日が変わった → 前日の snapshot を total に加算
      final yesterdaySteps = _datasource.loadSnapshotValue();
      lifetime += yesterdaySteps;
      await _datasource.saveLifetimeSteps(lifetime);
    }

    // 今日の snapshot を更新
    await _datasource.saveSnapshot(today, todaySteps);

    return lifetime;
  }

  /// 総歩数 (過去分の累計 + 今日の歩数)
  int loadTotalSteps(int todaySteps) {
    return _datasource.loadLifetimeSteps() + todaySteps;
  }

  static String _todayString() {
    final now = AppClock.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }
}
