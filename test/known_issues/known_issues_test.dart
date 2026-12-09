// 既知の不具合（報告書26 §1 の R1〜R9 ほか）を再現するテスト。
//
// ■ 方針
// - ここのテストは「本来あるべき正しい動作」を期待値として書いている。
//   現行コードでは失敗するため、skip を付けて通常の `flutter test` では実行しない。
// - 不具合を「正しい仕様」として固定しないために、保護テスト（test/protection/）とは分けている。
// - 再現の確認：`flutter test --run-skipped test/known_issues/` で実行すると失敗する（= 不具合が残っている）。
// - 修正したら、その不具合の skip を外し、通常のテストとして残す。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/models/daily_reward_state.dart';
import 'package:walk_pet/data/models/inventory_item.dart';
import 'package:walk_pet/data/models/streak_state.dart';
import 'package:walk_pet/domain/services/reward_service.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';

/// 指定した保存処理で1回だけ例外を投げる（= その瞬間にアプリが強制終了したのと同じ状態を作る）
class CrashingDatasource extends LocalDatasource {
  CrashingDatasource(super.prefs, {this.crashOn});

  /// 'saveInventory' / 'saveRewardState' / 'saveStreak' / 'saveSnapshot'
  String? crashOn;

  /// crashOn の処理を何回見送ってから例外を投げるか（0 = 次の1回で投げる）
  int skipCalls = 0;

  void _maybeCrash(String name) {
    if (crashOn != name) return;
    if (skipCalls > 0) {
      skipCalls--;
      return;
    }
    {
      crashOn = null;
      throw StateError('simulated crash in $name');
    }
  }

  @override
  Future<void> saveInventory(List<InventoryItem> items) async {
    _maybeCrash('saveInventory');
    return super.saveInventory(items);
  }

  @override
  Future<void> saveRewardState(DailyRewardState state) async {
    _maybeCrash('saveRewardState');
    return super.saveRewardState(state);
  }

  @override
  Future<void> saveStreak(StreakState state) async {
    _maybeCrash('saveStreak');
    return super.saveStreak(state);
  }

  @override
  Future<void> saveSnapshot(String date, int steps) async {
    _maybeCrash('saveSnapshot');
    return super.saveSnapshot(date, steps);
  }
}

const _skip = '既知の不具合（現行 v1.0.3）。修正後に skip を外す';

void main() {
  late FakeClock clock;
  late FakeHealthRepository health;
  late SharedPreferences prefs;
  late CrashingDatasource datasource;
  late ProviderContainer c;

  /// アプリを起動する（同じ保存データで ProviderContainer を作り直す = 再起動）
  void launch() {
    datasource = CrashingDatasource(prefs);
    c = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      localDatasourceProvider.overrideWithValue(datasource),
      healthRepositoryProvider.overrideWithValue(health),
    ]);
    addTearDown(c.dispose);
    c.listen(stepProvider, (_, _) {});
  }

  Future<void> syncLikeHome() async {
    await c.read(gameActionsProvider).refreshSteps();
    await c.read(gameActionsProvider).checkAndUpdateStreak();
  }

  Future<void> syncIgnoringCrash() async {
    try {
      await syncLikeHome();
    } on StateError {
      // 強制終了したものとみなす
    }
  }

  int count(String foodId) => c
      .read(inventoryProvider)
      .where((i) => i.foodId == foodId)
      .fold(0, (s, i) => s + i.count);

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 9, 9))..install();
    health = FakeHealthRepository(steps: 0);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    launch();
  });
  tearDown(() => clock.uninstall());

  test('R1 報酬：受け取り済みの記録の直後に強制終了すると、食材が失われる', () async {
    health.setSuccess(1200);
    await syncLikeHome();
    datasource.crashOn = 'saveInventory';
    try {
      await c.read(gameActionsProvider).claimReward('kinomi');
    } on StateError {
      // 強制終了
    }
    launch();
    await syncLikeHome();
    await c.read(gameActionsProvider).claimReward('kinomi');
    // 正しい動作：受け取った きのみ は1個ある（記録だけ残って食材なし、にはならない）
    expect(count('kinomi'), 1);
  }, skip: _skip);

  test('R3 連続ボーナス：きのみ追加の直後に強制終了すると、次回もう一度付与される', () async {
    for (var day = 1; day <= 2; day++) {
      health.setSuccess(1500);
      await syncLikeHome();
      clock.nextDay();
    }
    // 3日目：連続記録の保存（1回目の saveStreak）は成功 → きのみ追加
    //        → 受け取り済みの保存（2回目の saveStreak）で強制終了
    health.setSuccess(1500);
    datasource
      ..crashOn = 'saveStreak'
      ..skipCalls = 1;
    await syncIgnoringCrash();
    launch();
    await syncLikeHome();
    // 正しい動作：3日ボーナスは1回だけ（きのみ 1個）
    expect(count('kinomi'), 1);
  }, skip: _skip);

  test('R4 累計歩数：日付またぎの処理中に強制終了すると、前日分が二重に加算される', () async {
    health.setSuccess(3000);
    await syncLikeHome();
    clock.nextDay();
    health.setSuccess(100);
    datasource.crashOn = 'saveSnapshot';
    await syncIgnoringCrash();
    launch();
    await syncLikeHome();
    // 正しい動作：前日分 3000 は1回だけ
    expect(prefs.getInt('lifetime_steps_total'), 3000);
  }, skip: _skip);

  test('R5 並行実行：起動直後の同期と復帰時の同期が重なると、前日分が二重に加算される',
      () async {
    health.setSuccess(3000);
    await syncLikeHome();
    clock.nextDay();
    health
      ..setSuccess(100)
      ..delay = const Duration(milliseconds: 10);
    await Future.wait([syncLikeHome(), syncLikeHome()]);
    // 正しい動作：前日分 3000 は1回だけ
    expect(prefs.getInt('lifetime_steps_total'), 3000);
  }, skip: _skip);

  test('R9 取得失敗：その日の最後の同期が失敗だと、前日分が 0 として累計に加わる', () async {
    health.setSuccess(3000);
    await syncLikeHome();
    health.setFailure(); // 同じ日の夜、取得に失敗（0歩として保存される）
    await syncLikeHome();
    clock.nextDay();
    health.setSuccess(100);
    await syncLikeHome();
    // 正しい動作：取得できていた 3000 が累計に入る
    expect(prefs.getInt('lifetime_steps_total'), 3000);
  }, skip: _skip);

  test('K1 日付またぎ：アプリを開いたまま日付が変わると、前日の「受取済み」が残り今日の報酬を受け取れない',
      () async {
    health.setSuccess(1500);
    await syncLikeHome();
    await c.read(gameActionsProvider).claimReward('kinomi');
    clock.nextDay();
    health.setSuccess(1500);
    await syncLikeHome(); // 復帰時と同じ処理
    final status = c
        .read(rewardStatusListProvider)
        .firstWhere((r) => r.food.id == 'kinomi')
        .status;
    // 正しい動作：新しい日なので受け取れる
    expect(status, RewardStatusType.available);
  }, skip: _skip);
}
