// Phase 1a 手順3：現行動作の保護（保存データの読み書き）
//
// v1.0.3 が実際に保存している形式（キー名・JSON の項目・enum の番号）を
// そのまま読み書きできることを固定する。将来の移行（v1.2）で
// 既存ユーザーのデータを正しく読むための基準になる。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/models/daily_reward_state.dart';
import 'package:walk_pet/data/models/inventory_item.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/models/streak_state.dart';
import 'package:walk_pet/data/repositories/save_repository.dart';

import '../helpers/fake_clock.dart';

/// v1.0.3 の保存データの例（キー名・形式は lib/data/datasources/local_datasource.dart と同じ）
Map<String, Object> v103Fixture() => {
      'pet_data': jsonEncode({
        'id': 'pet_001',
        'name': 'ぴよすけ',
        'exp': 7,
        'stage': 1, // PetStage.stage2
        'form': 2, // PetForm.werewolf
        'formUntilDate': '2026-12-11T09:00:00.000',
      }),
      'inventory_data': jsonEncode([
        {'foodId': 'kinomi', 'count': 3},
        {'foodId': 'mystery_berry', 'count': 1},
      ]),
      'reward_state_data': jsonEncode({
        'date': '2026-12-09',
        'claimedRewardIds': ['kinomi', 'ninjin'],
      }),
      'last_fed_at': '2026-12-09T08:30:00.000',
      'streak_data': jsonEncode({
        'currentStreak': 4,
        'lastSuccessDate': '2026-12-08',
        'bonusClaimed3': true,
        'bonusClaimed7': false,
      }),
      'lifetime_steps_total': 123456,
      'daily_step_snapshot_date': '2026-12-09',
      'daily_step_snapshot_value': 2345,
      'onboarding_completed': true,
      'intro_shown': true,
      'ads_bootstrap_done': true,
    };

void main() {
  late FakeClock clock;

  setUp(() => clock = FakeClock(DateTime(2026, 12, 9, 10))..install());
  tearDown(() => clock.uninstall());

  Future<LocalDatasource> ds(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return LocalDatasource(await SharedPreferences.getInstance());
  }

  group('v1.0.3 形式の読み込み', () {
    test('ペット：名前・EXP・段階（番号）・変身（番号）・期限', () async {
      final pet = (await ds(v103Fixture())).loadPet();
      expect(pet.id, 'pet_001');
      expect(pet.name, 'ぴよすけ');
      expect(pet.exp, 7);
      expect(pet.stage, PetStage.stage2);
      expect(pet.form, PetForm.werewolf);
      expect(pet.formUntilDate, '2026-12-11T09:00:00.000');
    });

    test('ペット：form がない古いデータは通常の姿として読む', () async {
      final f = v103Fixture();
      f['pet_data'] = jsonEncode(
          {'id': 'pet_001', 'name': 'ぴよすけ', 'exp': 2, 'stage': 0});
      final pet = (await ds(f)).loadPet();
      expect(pet.form, PetForm.normal);
      expect(pet.formUntilDate, isNull);
    });

    test('ペット：form の番号が範囲外なら通常の姿として読む', () async {
      final f = v103Fixture();
      f['pet_data'] = jsonEncode({
        'id': 'pet_001', 'name': 'ぴよすけ', 'exp': 2, 'stage': 0, 'form': 99
      });
      expect((await ds(f)).loadPet().form, PetForm.normal);
    });

    test('在庫', () async {
      final inv = (await ds(v103Fixture())).loadInventory();
      expect(inv.map((i) => '${i.foodId}:${i.count}').toList(),
          ['kinomi:3', 'mystery_berry:1']);
    });

    test('今日の報酬の受け取り状態（同じ日付なら読み込む）', () async {
      final r = (await ds(v103Fixture())).loadRewardState();
      expect(r.date, '2026-12-09');
      expect(r.claimedRewardIds, ['kinomi', 'ninjin']);
    });

    test('報酬の受け取り状態は、日付が変わっていれば空に戻る', () async {
      clock.nextDay();
      final r = (await ds(v103Fixture())).loadRewardState();
      expect(r.date, '2026-12-10');
      expect(r.claimedRewardIds, isEmpty);
    });

    test('最後にごはんをあげた時刻・連続記録・累計歩数・スナップショット', () async {
      final d = await ds(v103Fixture());
      expect(d.loadLastFedAt(), DateTime(2026, 12, 9, 8, 30));
      final s = d.loadStreak();
      expect(s.currentStreak, 4);
      expect(s.lastSuccessDate, '2026-12-08');
      expect(s.bonusClaimed3, isTrue);
      expect(s.bonusClaimed7, isFalse);
      expect(d.loadLifetimeSteps(), 123456);
      expect(d.loadSnapshotDate(), '2026-12-09');
      expect(d.loadSnapshotValue(), 2345);
    });

    test('オンボーディング・イントロの表示済みフラグ', () async {
      final d = await ds(v103Fixture());
      expect(d.isOnboardingCompleted(), isTrue);
      expect(d.isIntroShown(), isTrue);
    });
  });

  group('データがない（新規インストール）ときの初期値', () {
    test('すべて初期値で読める', () async {
      final d = await ds({});
      expect(d.loadPet().name, 'ぴよすけ');
      expect(d.loadPet().exp, 0);
      expect(d.loadInventory(), isEmpty);
      expect(d.loadRewardState().claimedRewardIds, isEmpty);
      expect(d.loadLastFedAt(), isNull);
      expect(d.loadStreak().currentStreak, 0);
      expect(d.loadLifetimeSteps(), 0);
      expect(d.loadSnapshotDate(), isNull);
      expect(d.loadSnapshotValue(), 0);
      expect(d.isOnboardingCompleted(), isFalse);
      expect(d.isIntroShown(), isFalse);
    });
  });

  group('書き込み → 読み込みの往復（キー名・形式が変わらないこと）', () {
    test('保存したキー名と JSON の項目が v1.0.3 と同じ', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final d = LocalDatasource(prefs);
      await d.savePet(const Pet(
          id: 'pet_001', name: 'もちこ', exp: 12, stage: PetStage.stage3));
      await d.saveInventory(const [InventoryItem(foodId: 'ninjin', count: 2)]);
      await d.saveRewardState(
          const DailyRewardState(date: '2026-12-09', claimedRewardIds: ['kinomi']));
      await d.saveLastFedAt(DateTime(2026, 12, 9, 9));
      await d.saveStreak(const StreakState(currentStreak: 2, lastSuccessDate: '2026-12-09'));
      await d.saveLifetimeSteps(5000);
      await d.saveSnapshot('2026-12-09', 777);
      await d.setOnboardingCompleted(true);
      await d.setIntroShown(true);

      expect(prefs.getKeys(), {
        'pet_data', 'inventory_data', 'reward_state_data', 'last_fed_at',
        'streak_data', 'lifetime_steps_total', 'daily_step_snapshot_date',
        'daily_step_snapshot_value', 'onboarding_completed', 'intro_shown',
      });
      expect(jsonDecode(prefs.getString('pet_data')!), {
        'id': 'pet_001', 'name': 'もちこ', 'exp': 12, 'stage': 2, 'form': 0,
        'formUntilDate': null,
      });
      expect(jsonDecode(prefs.getString('inventory_data')!),
          [{'foodId': 'ninjin', 'count': 2}]);
      expect(prefs.getInt('lifetime_steps_total'), 5000);
      expect(prefs.getInt('daily_step_snapshot_value'), 777);
    });

    test('SaveRepository.saveAll でペット・在庫・報酬をまとめて保存できる', () async {
      SharedPreferences.setMockInitialValues({});
      final d = LocalDatasource(await SharedPreferences.getInstance());
      final repo = SaveRepository(d);
      await repo.saveAll(
        pet: Pet.defaultPet.copyWith(exp: 3),
        inventory: const [InventoryItem(foodId: 'kinomi', count: 1)],
        rewardState: DailyRewardState.today().claim('kinomi'),
      );
      expect(repo.loadPet().exp, 3);
      expect(repo.loadInventory().single.count, 1);
      expect(repo.loadRewardState().hasClaimed('kinomi'), isTrue);
    });
  });

  group('データの初期化（resetAll）', () {
    test('ゲームデータは消え、オンボーディング・イントロ・広告初期化の印は残る', () async {
      SharedPreferences.setMockInitialValues(v103Fixture());
      final prefs = await SharedPreferences.getInstance();
      await LocalDatasource(prefs).resetAll();
      expect(prefs.getKeys(),
          {'onboarding_completed', 'intro_shown', 'ads_bootstrap_done'});
    });
  });
}
