// Phase 1a 手順4：保存データの安全な読み込み（R7 の修正）
//
// 壊れた JSON・型違い・欠けた項目があっても、
// - 例外を投げずに読み込める（起動できる）
// - 元の値が corrupt_<キー> に残る（上書きされない）
// - 読める項目はできるだけ残る
// - 正常なデータは今までと同じに読める
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';

void main() {
  late FakeClock clock;
  setUp(() => clock = FakeClock(DateTime(2026, 12, 9, 10))..install());
  tearDown(() => clock.uninstall());

  Future<(LocalDatasource, SharedPreferences)> open(
      Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    final prefs = await SharedPreferences.getInstance();
    return (LocalDatasource(prefs), prefs);
  }

  group('R7：壊れたデータでも起動できる（アプリ全体）', () {
    test('すべてのキーが壊れていても、Provider がすべて作れる', () async {
      SharedPreferences.setMockInitialValues({
        'pet_data': '{壊れた',
        'inventory_data': 'null',
        'reward_state_data': '[1,2]',
        'last_fed_at': 'きのう',
        'streak_data': '"abc"',
        'lifetime_steps_total': 'たくさん',
        'daily_step_snapshot_date': 20261209,
        'daily_step_snapshot_value': 'x',
        'onboarding_completed': 'yes',
        'intro_shown': 1,
      });
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        healthRepositoryProvider.overrideWithValue(FakeHealthRepository()),
      ]);
      addTearDown(c.dispose);

      expect(c.read(petProvider), Pet.defaultPet);
      expect(c.read(inventoryProvider), isEmpty);
      expect(c.read(rewardStateProvider).claimedRewardIds, isEmpty);
      expect(c.read(streakProvider).currentStreak, 0);
      expect(c.read(emotionProvider), isNotNull);
      expect(c.read(onboardingCompletedProvider), isFalse);
      expect(c.read(localDatasourceProvider).loadLifetimeSteps(), 0);
    });
  });

  group('ペット', () {
    test('JSON として壊れている → 初期のペット、元の文字列を退避', () async {
      final (ds, prefs) = await open({'pet_data': '{"id":"pet_001","na'});
      expect(ds.loadPet(), Pet.defaultPet);
      expect(prefs.getString('corrupt_pet_data'), '{"id":"pet_001","na');
      expect(ds.loadIssues, {'pet_data'});
    });

    test('EXP が小数・段階の番号が範囲外 → 名前と EXP は残し、段階は EXP から決める', () async {
      final (ds, _) = await open({
        'pet_data': jsonEncode(
            {'id': 'pet_001', 'name': 'もちこ', 'exp': 7.0, 'stage': 9}),
      });
      final pet = ds.loadPet();
      expect(pet.name, 'もちこ');
      expect(pet.exp, 7);
      expect(pet.stage, PetStage.stage2);
    });

    test('名前が欠けている → 名前だけ初期値、ほかは残す', () async {
      final (ds, _) = await open({
        'pet_data': jsonEncode({'id': 'pet_001', 'exp': 12, 'stage': 2}),
      });
      final pet = ds.loadPet();
      expect(pet.name, 'ぴよすけ');
      expect(pet.exp, 12);
      expect(pet.stage, PetStage.stage3);
    });

    test('読めた段階は尊重する（成長を後退させない）', () async {
      final (ds, _) = await open({
        'pet_data': jsonEncode(
            {'id': 'pet_001', 'name': 1, 'exp': 2, 'stage': 2}),
      });
      expect(ds.loadPet().stage, PetStage.stage3);
    });

    test('変身中だが期限が読めない → 通常の姿に戻す', () async {
      final (ds, _) = await open({
        'pet_data': jsonEncode({
          'id': 'pet_001', 'name': 'ぴよすけ', 'exp': '3', 'stage': 0,
          'form': 2, 'formUntilDate': 'あした'
        }),
      });
      final pet = ds.loadPet();
      expect(pet.form, PetForm.normal);
      expect(pet.formUntilDate, isNull);
      expect(pet.exp, 3);
    });
  });

  group('在庫', () {
    test('一部の食材だけ壊れている → 読める食材は残す', () async {
      final (ds, prefs) = await open({
        'inventory_data': jsonEncode([
          {'foodId': 'kinomi', 'count': 3},
          {'foodId': 'ninjin', 'count': 'たくさん'},
          'ごみ',
          {'count': 2},
          {'foodId': 'osakana', 'count': 2.0},
        ]),
      });
      expect(ds.loadInventory().map((i) => '${i.foodId}:${i.count}'),
          ['kinomi:3', 'osakana:2']);
      expect(prefs.getString('corrupt_inventory_data'), contains('たくさん'));
    });

    test('リストでない → 空', () async {
      final (ds, _) = await open({'inventory_data': '{"kinomi":3}'});
      expect(ds.loadInventory(), isEmpty);
    });
  });

  group('報酬の受け取り状態', () {
    test('今日の日付は読めて、リストに混ざりもの → 読めるものは残す', () async {
      final (ds, _) = await open({
        'reward_state_data': jsonEncode({
          'date': '2026-12-09',
          'claimedRewardIds': ['kinomi', 3, null],
        }),
      });
      expect(ds.loadRewardState().claimedRewardIds, ['kinomi']);
    });

    test('日付が読めない → 今日はまだ受け取っていない扱い（もう一度受け取れる側）', () async {
      final (ds, _) = await open({
        'reward_state_data': jsonEncode({'claimedRewardIds': ['kinomi']}),
      });
      final r = ds.loadRewardState();
      expect(r.date, '2026-12-09');
      expect(r.claimedRewardIds, isEmpty);
    });
  });

  group('連続記録', () {
    test('日数が文字列 → 読めれば使う。ボーナスの状態が欠けていて3日以上なら受け取り済み扱い', () async {
      final (ds, _) = await open({
        'streak_data': jsonEncode(
            {'currentStreak': '4', 'lastSuccessDate': '2026-12-08'}),
      });
      final s = ds.loadStreak();
      expect(s.currentStreak, 4);
      expect(s.lastSuccessDate, '2026-12-08');
      expect(s.bonusClaimed3, isTrue, reason: '二重付与を防ぐ');
      expect(s.bonusClaimed7, isFalse);
    });

    test('項目が欠けているだけ（v1.0.3 の正常な読み方）は破損として扱わない', () async {
      final (ds, prefs) = await open({'streak_data': '{}'});
      expect(ds.loadStreak().currentStreak, 0);
      expect(ds.loadIssues, isEmpty);
      expect(prefs.containsKey('corrupt_streak_data'), isFalse);
    });
  });

  group('数値・日付・フラグ', () {
    test('累計歩数が文字列の数字 → 数値として読む（記録は残す）', () async {
      final (ds, prefs) = await open({'lifetime_steps_total': '123456'});
      expect(ds.loadLifetimeSteps(), 123456);
      expect(prefs.getString('corrupt_lifetime_steps_total'), '123456');
    });

    test('累計歩数が読めない・負 → 0', () async {
      expect((await open({'lifetime_steps_total': 'abc'})).$1.loadLifetimeSteps(), 0);
      expect((await open({'lifetime_steps_total': -5})).$1.loadLifetimeSteps(), 0);
    });

    test('スナップショットの日付が日付でない → なし扱い（前日分を加算しない）', () async {
      final (ds, _) = await open({
        'daily_step_snapshot_date': 'きのう',
        'daily_step_snapshot_value': 3000,
      });
      expect(ds.loadSnapshotDate(), isNull);
      expect(ds.loadSnapshotValue(), 3000);
    });

    test('食事時刻が読めない → なし（退避あり）', () async {
      final (ds, prefs) = await open({'last_fed_at': 'さっき'});
      expect(ds.loadLastFedAt(), isNull);
      expect(prefs.getString('corrupt_last_fed_at'), 'さっき');
    });
  });

  group('退避の扱い', () {
    test('退避は最初の元データを残し、上書きしない', () async {
      final (ds, prefs) = await open({'pet_data': 'はじめの壊れ方'});
      ds.loadPet();
      await prefs.setString('pet_data', '別の壊れ方');
      LocalDatasource(prefs).loadPet();
      expect(prefs.getString('corrupt_pet_data'), 'はじめの壊れ方');
    });

    test('読み込むだけでは、壊れた元のキーを書き換えない', () async {
      final (ds, prefs) = await open({'pet_data': '{壊れた'});
      ds.loadPet();
      expect(prefs.getString('pet_data'), '{壊れた');
    });

    test('次に保存すると、直した値が通常のキーに書かれ、退避は残る', () async {
      final (ds, prefs) = await open({
        'pet_data': jsonEncode({'id': 'pet_001', 'name': 'もちこ', 'exp': 7.0}),
      });
      await ds.savePet(ds.loadPet());
      final fresh = LocalDatasource(prefs);
      expect(fresh.loadPet().exp, 7);
      expect(fresh.loadIssues, isEmpty);
      expect(prefs.containsKey('corrupt_pet_data'), isTrue);
    });

    test('loadCorruptBackups で退避の一覧を取れる', () async {
      final (ds, _) = await open({'pet_data': 'x', 'inventory_data': 'y'});
      ds.loadPet();
      ds.loadInventory();
      expect(ds.loadCorruptBackups(), {'pet_data': 'x', 'inventory_data': 'y'});
    });
  });

  group('正常なデータは今までと同じ', () {
    test('正常なデータでは破損の記録も退避も起きない', () async {
      final (ds, prefs) = await open({
        'pet_data': jsonEncode({
          'id': 'pet_001', 'name': 'ぴよすけ', 'exp': 7, 'stage': 1,
          'form': 0, 'formUntilDate': null
        }),
        'inventory_data': jsonEncode([{'foodId': 'kinomi', 'count': 0}]),
        'reward_state_data':
            jsonEncode({'date': '2026-12-09', 'claimedRewardIds': []}),
        'last_fed_at': '2026-12-09T08:00:00.000',
        'streak_data': jsonEncode({'currentStreak': 1}),
        'lifetime_steps_total': 0,
        'daily_step_snapshot_date': '2026-12-09',
        'daily_step_snapshot_value': 0,
        'onboarding_completed': true,
        'intro_shown': false,
      });
      ds
        ..loadPet()
        ..loadInventory()
        ..loadRewardState()
        ..loadLastFedAt()
        ..loadStreak()
        ..loadLifetimeSteps()
        ..loadSnapshotDate()
        ..loadSnapshotValue()
        ..isOnboardingCompleted()
        ..isIntroShown();
      expect(ds.loadIssues, isEmpty);
      expect(prefs.getKeys().where((k) => k.startsWith('corrupt_')), isEmpty);
      // count 0 の在庫も、v1.0.3 と同じくそのまま読む
      expect(ds.loadInventory().single.count, 0);
    });
  });

  group('アップデート前の控え（backup_v1_*）', () {
    test('1回だけ作られ、2回目以降は上書きされない', () async {
      final (ds, prefs) = await open({
        'pet_data': '{"id":"pet_001","name":"ぴよすけ","exp":3,"stage":0}',
        'lifetime_steps_total': 5000,
        'onboarding_completed': true,
      });
      await ds.ensureLegacyBackup();
      expect(prefs.getString('backup_v1_pet_data'), contains('"exp":3'));
      expect(prefs.getInt('backup_v1_lifetime_steps_total'), 5000);
      expect(prefs.containsKey('backup_v1_onboarding_completed'), isFalse,
          reason: 'ゲームデータだけが対象');
      expect(prefs.containsKey(LocalDatasource.legacyBackupDoneKey), isTrue);

      await prefs.setInt('lifetime_steps_total', 9999);
      await ds.ensureLegacyBackup();
      expect(prefs.getInt('backup_v1_lifetime_steps_total'), 5000);
    });

    test('壊れたデータもそのまま控える', () async {
      final (ds, prefs) = await open({'pet_data': '{壊れた'});
      await ds.ensureLegacyBackup();
      expect(prefs.getString('backup_v1_pet_data'), '{壊れた');
    });
  });

  group('初期化（resetAll）との整合', () {
    test('退避・控えも消える。控えの作成済みの印とフラグは残り、控えは作り直されない', () async {
      final (ds, prefs) = await open({
        'pet_data': '{壊れた',
        'onboarding_completed': true,
        'intro_shown': true,
        'ads_bootstrap_done': true,
      });
      await ds.ensureLegacyBackup();
      ds.loadPet();
      expect(prefs.containsKey('corrupt_pet_data'), isTrue);

      await ds.resetAll();
      expect(prefs.getKeys(), {
        'onboarding_completed', 'intro_shown', 'ads_bootstrap_done',
        LocalDatasource.legacyBackupDoneKey,
      });
      expect(ds.loadIssues, isEmpty);

      await ds.ensureLegacyBackup();
      expect(prefs.getKeys().where((k) => k.startsWith('backup_v1_') &&
          k != LocalDatasource.legacyBackupDoneKey), isEmpty);
    });
  });
}
