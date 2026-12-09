// 既知の不具合（報告書26 §1 の R1〜R9 ほか）の再現テストと、その対応状況。
//
// ■ 3つのグループ
// 1. 「対応済み」（skip なし）
//    Phase 1a 手順3で作った再現テスト（R1・R3・R4・R5・R9・K1）の skip を外したもの。
//    期待値（本来あるべき正しい動作）は変えていない。R2 は手順6で追加。
//    R5・K1 は、画面が呼ぶ入口が GameActions.sync に変わったため、呼び出し方だけ sync に合わせた。
// 2. 「暫定対応で許容する挙動」（skip なし）
//    Phase 1a は SharedPreferences の複数キーへの保存のままなので、保存の順番を変えても
//    強制終了の位置によっては不整合が残る。そのとき「どちらに倒れるか」（失う側か二重の側か）を固定する。
//    これは最終的な正しい動作ではない（グループ3が最終目標）。
// 3. 「Phase 1b で完全対応」（skip）
//    同じ強制終了の位置で、最終的にあるべき動作。Phase 1b（SQLite のトランザクション）で skip を外す。
//    `flutter test --run-skipped test/known_issues/` で実行すると失敗する（= まだ残っている）。
//
// 強制終了は、指定した保存処理で例外を投げる CrashingDatasource で再現する。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/models/daily_reward_state.dart';
import 'package:walk_pet/data/models/inventory_item.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/models/streak_state.dart';
import 'package:walk_pet/domain/services/reward_service.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';

/// 指定した保存処理で1回だけ例外を投げる（= その瞬間にアプリが強制終了したのと同じ状態を作る）
class CrashingDatasource extends LocalDatasource {
  CrashingDatasource(super.prefs);

  /// 'savePet' / 'saveInventory' / 'saveRewardState' / 'saveStreak' /
  /// 'saveSnapshot' / 'saveLifetimeSteps'
  String? crashOn;

  /// crashOn の処理を何回見送ってから例外を投げるか（0 = 次の1回で投げる）
  int skipCalls = 0;

  void _maybeCrash(String name) {
    if (crashOn != name) return;
    if (skipCalls > 0) {
      skipCalls--;
      return;
    }
    crashOn = null;
    throw StateError('simulated crash in $name');
  }

  void crashAt(String name, {int skip = 0}) {
    crashOn = name;
    skipCalls = skip;
  }

  @override
  Future<void> savePet(Pet pet) async {
    _maybeCrash('savePet');
    return super.savePet(pet);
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

  @override
  Future<void> saveLifetimeSteps(int total) async {
    _maybeCrash('saveLifetimeSteps');
    return super.saveLifetimeSteps(total);
  }
}

const _phase1b = 'Phase 1b（SQLite のトランザクション）で完全対応。対応後に skip を外す';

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

  GameActions actions() => c.read(gameActionsProvider);

  /// 画面と同じ入口で同期する（起動時と同じく権限も確認する）
  Future<HomeSyncResult> sync([SyncReason r = SyncReason.launch]) =>
      actions().sync(r);

  /// 強制終了を無視して進める
  Future<void> crashing(Future<Object?> Function() f) async {
    try {
      await f();
    } on StateError {
      // 強制終了したものとみなす
    }
  }

  int count(String foodId) => c
      .read(inventoryProvider)
      .where((i) => i.foodId == foodId)
      .fold(0, (s, i) => s + i.count);

  int lifetime() => prefs.getInt('lifetime_steps_total') ?? 0;

  /// 2日分の連続記録を作り、3日目の朝にする
  Future<void> twoDaysWalked() async {
    for (var day = 1; day <= 2; day++) {
      health.setSuccess(1500);
      await sync(SyncReason.launch);
      clock.nextDay();
    }
    health.setSuccess(1500);
  }

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 9, 9))..install();
    health = FakeHealthRepository(steps: 0);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    launch();
  });
  tearDown(() => clock.uninstall());

  // ===========================================================================
  group('1. 対応済み（Phase 1a 手順5・6）', () {
    test('R1 報酬：受け取りの途中で強制終了しても、食材が失われない', () async {
      health.setSuccess(1200);
      await sync();
      datasource.crashAt('saveInventory');
      await crashing(() => actions().claimReward('kinomi'));
      launch();
      await sync();
      await actions().claimReward('kinomi');
      // 正しい動作：受け取った きのみ は1個ある（記録だけ残って食材なし、にはならない）
      expect(count('kinomi'), 1);
    });

    test('R2 ごはん：途中で強制終了しても、食材だけ減ってペットが育たない、は起きない', () async {
      await prefs.setString('inventory_data', '[{"foodId":"kinomi","count":1}]');
      launch();
      datasource.crashAt('savePet');
      await crashing(() => actions().feedPet('kinomi'));
      launch();
      expect(c.read(petProvider).exp, 0);
      expect(count('kinomi'), 1, reason: 'ペットが変わっていないので、食材も残る');
    });

    test('R3 連続ボーナス：受け取りの途中で強制終了しても、次回もう一度付与されない', () async {
      await twoDaysWalked();
      // 3日目：連続記録の保存（1回目）は成功 → 受け取り済みの保存（2回目）で強制終了
      datasource.crashAt('saveStreak', skip: 1);
      await crashing(() => sync());
      launch();
      await sync();
      // 正しい動作：3日ボーナスは1回だけ（きのみ 1個）
      expect(count('kinomi'), 1);
    });

    test('R4 累計歩数：日付またぎの処理中に強制終了しても、前日分が二重に加算されない', () async {
      health.setSuccess(3000);
      await sync();
      clock.nextDay();
      health.setSuccess(100);
      datasource.crashAt('saveSnapshot');
      await crashing(() => sync());
      launch();
      await sync();
      // 正しい動作：前日分 3000 は1回だけ
      expect(lifetime(), 3000);
    });

    test('R5 並行実行：起動直後の同期と復帰時の同期が重なっても、前日分は1回だけ', () async {
      health.setSuccess(3000);
      await sync();
      clock.nextDay();
      health
        ..setSuccess(100)
        ..delay = const Duration(milliseconds: 10);
      await Future.wait([sync(SyncReason.launch), sync(SyncReason.resume)]);
      // 正しい動作：前日分 3000 は1回だけ
      expect(lifetime(), 3000);
    });

    test('R5（参考）：入口を通さずに歩数の更新が重なっても、前日分は1回だけ', () async {
      health.setSuccess(3000);
      await actions().refreshSteps();
      clock.nextDay();
      health
        ..setSuccess(100)
        ..delay = const Duration(milliseconds: 10);
      await Future.wait([actions().refreshSteps(), actions().refreshSteps()]);
      expect(lifetime(), 3000);
    });

    test('R9 取得失敗：その日の最後の同期が失敗でも、前日分は取得できていた値で累計に入る', () async {
      health.setSuccess(3000);
      await sync();
      health.setFailure(); // 同じ日の夜、取得に失敗
      await sync();
      expect(c.read(totalStepsProvider), 3000, reason: '失敗しても表示は前回の値');
      clock.nextDay();
      health.setSuccess(100);
      await sync();
      // 正しい動作：取得できていた 3000 が累計に入る
      expect(lifetime(), 3000);
    });

    test('K1 日付またぎ：開いたまま日付が変わっても、復帰すると今日の報酬を受け取れる', () async {
      health.setSuccess(1500);
      await sync();
      await actions().claimReward('kinomi');
      clock.nextDay();
      health.setSuccess(1500);
      await sync(SyncReason.resume);
      final status = c
          .read(rewardStatusListProvider)
          .firstWhere((r) => r.food.id == 'kinomi')
          .status;
      // 正しい動作：新しい日なので受け取れる
      expect(status, RewardStatusType.available);
    });
  });

  // ===========================================================================
  group('2. 暫定対応で許容する挙動（最終的な正しい動作ではない）', () {
    test('R1：在庫を増やした直後に強制終了 → 同じ日にもう一度受け取れる（二重の側）', () async {
      health.setSuccess(1200);
      await sync();
      datasource.crashAt('saveRewardState');
      await crashing(() => actions().claimReward('kinomi'));
      launch();
      await sync();
      expect(await actions().claimReward('kinomi'), isTrue);
      expect(count('kinomi'), 2);
    });

    test('R2：ペットを保存した直後に強制終了 → 食材が減らずに残る', () async {
      await prefs.setString('inventory_data', '[{"foodId":"kinomi","count":1}]');
      launch();
      datasource.crashAt('saveInventory');
      await crashing(() => actions().feedPet('kinomi'));
      launch();
      expect(c.read(petProvider).exp, 1);
      expect(count('kinomi'), 1);
    });

    test('R3：受け取り済みにした直後に強制終了 → きのみ1個を取りこぼす', () async {
      await twoDaysWalked();
      datasource.crashAt('saveInventory');
      await crashing(() => sync());
      launch();
      await sync();
      expect(c.read(streakProvider).bonusClaimed3, isTrue);
      expect(count('kinomi'), 0);
    });

    test('R4：今日のスナップショットを保存した直後に強制終了 → 前日分を取りこぼす', () async {
      health.setSuccess(3000);
      await sync();
      clock.nextDay();
      health.setSuccess(100);
      datasource.crashAt('saveLifetimeSteps');
      await crashing(() => sync());
      launch();
      await sync();
      expect(lifetime(), 0);
    });
  });

  // ===========================================================================
  group('3. Phase 1b で完全対応（最終的にあるべき動作）', () {
    test('R1：どこで強制終了しても、受け取りは「記録と食材の両方」か「どちらもなし」', () async {
      health.setSuccess(1200);
      await sync();
      datasource.crashAt('saveRewardState');
      await crashing(() => actions().claimReward('kinomi'));
      launch();
      await sync();
      await actions().claimReward('kinomi');
      expect(count('kinomi'), 1);
    }, skip: _phase1b);

    test('R2：どこで強制終了しても、ごはんは「EXP と食材の両方」か「どちらもなし」', () async {
      await prefs.setString('inventory_data', '[{"foodId":"kinomi","count":1}]');
      launch();
      datasource.crashAt('saveInventory');
      await crashing(() => actions().feedPet('kinomi'));
      launch();
      final exp = c.read(petProvider).exp;
      final left = count('kinomi');
      expect((exp == 1 && left == 0) || (exp == 0 && left == 1), isTrue,
          reason: 'exp=$exp, 残り=$left');
    }, skip: _phase1b);

    test('R3：どこで強制終了しても、連続ボーナスは1回だけ・必ず付与される', () async {
      await twoDaysWalked();
      datasource.crashAt('saveInventory');
      await crashing(() => sync());
      launch();
      await sync();
      expect(count('kinomi'), 1);
    }, skip: _phase1b);

    test('R4：どこで強制終了しても、前日分は1回だけ・必ず累計に入る', () async {
      health.setSuccess(3000);
      await sync();
      clock.nextDay();
      health.setSuccess(100);
      datasource.crashAt('saveLifetimeSteps');
      await crashing(() => sync());
      launch();
      await sync();
      expect(lifetime(), 3000);
    }, skip: _phase1b);
  });
}
