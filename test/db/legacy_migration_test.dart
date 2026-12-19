import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/core/clock.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/game_db_reader.dart';
import 'package:walk_pet/data/db/legacy_migrator.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/repositories/game_repository.dart';

import '../helpers/fake_clock.dart';
import '../helpers/test_harness.dart';
import 'db_test_support.dart';

/// Phase 1b 1b-3：旧データ（v1.0.3・Phase 1a）→ SQLite の移行（報告書63）
void main() {
  late FakeClock clock;
  late StorageLocations loc;
  const today = '2026-12-10';

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 10, 10));
    clock.install();
    addTearDown(clock.uninstall);
    loc = await tempLocations();
    addTearDown(() => LegacyMigrator.debugBeforeVerify = null);
  });

  Future<GameDatabase> open() async {
    final db = await GameDatabase.open(testDbFactory, loc);
    addTearDown(() async {
      try {
        await db.close();
      } catch (_) {}
    });
    return db;
  }

  /// v1.0.3 の保存データ（遊んでいる途中の状態）
  Map<String, Object> v103({
    String? snapshotDate = today,
    Object snapshotValue = 3000,
    Object lifetime = 50000,
  }) =>
      {
        'pet_data': jsonEncode({
          'id': 'pet_001',
          'name': 'もちこ🍡',
          'exp': 7,
          'stage': 1,
          'form': 1,
          'formUntilDate': '2026-12-12T10:00:00.000',
        }),
        'inventory_data': jsonEncode([
          {'foodId': 'kinomi', 'count': 2},
          {'foodId': 'ninjin', 'count': 1},
        ]),
        'reward_state_data': jsonEncode({
          'date': today,
          'claimedRewardIds': ['kinomi', 'ninjin'],
        }),
        'last_fed_at': '2026-12-10T08:00:00.000',
        'streak_data': jsonEncode({
          'currentStreak': 4,
          'lastSuccessDate': '2026-12-09',
          'bonusClaimed3': true,
          'bonusClaimed7': false,
        }),
        'lifetime_steps_total': lifetime,
        'daily_step_snapshot_date': ?snapshotDate,
        'daily_step_snapshot_value': snapshotValue,
        'onboarding_completed': true,
        'intro_shown': true,
      };

  /// Phase 1a（1.2.0+17）の保存データ：v1.0.3 と同じキー＋控え・広告の回数
  Map<String, Object> phase1a() {
    final base = v103();
    return {
      ...base,
      for (final k in LocalDatasource.gameDataKeys)
        if (base[k] != null) 'backup_v1_$k': base[k]!,
      'backup_v1_created_at': '2026-12-01T09:00:00.000',
      'rewarded_ad_date': today,
      'rewarded_ad_count': 2,
      'ads_bootstrap_done': true,
    };
  }

  Map<String, Object?> dump(SharedPreferences prefs) =>
      {for (final k in prefs.getKeys()) k: prefs.get(k)};

  Future<void> expectMigrated(GameDatabase db) async {
    final pet = (await GameDbReader.readPet(db.reader))!;
    expect(pet.id, 'pet_001');
    expect(pet.name, 'もちこ🍡');
    expect(pet.exp, 7);
    expect(pet.stage, PetStage.stage2);
    expect(pet.form, PetForm.fairy);
    expect(pet.formUntilDate, '2026-12-12T10:00:00.000');
    expect(await GameDbReader.readLastFedAt(db.reader), DateTime(2026, 12, 10, 8));
    expect(await GameDbReader.readInventory(db.reader), {'kinomi': 2, 'ninjin': 1});
    expect(await GameDbReader.readRewardClaims(db.reader, today), {'kinomi', 'ninjin'});
    final s = await GameDbReader.readStreak(db.reader);
    expect([s.currentStreak, s.lastSuccessDate, s.bonusClaimed3, s.bonusClaimed7],
        [4, '2026-12-09', true, false]);
    expect(await db.isMigrated(), isTrue);
  }

  group('移行元ごと', () {
    test('v1.0.3 から直接：すべての項目が一致し、旧データは変わらない', () async {
      final prefs = await preparePrefs(v103());
      final before = dump(prefs);
      final db = await open();
      expect(await LegacyMigrator(db, prefs).migrate(), MigrationOutcome.migrated);
      await expectMigrated(db);
      expect(await GameDbReader.readCumulativeSteps(db.reader), 53000);
      expect(await GameDbReader.readAdRewardCount(db.reader, today), 0);
      // 旧データは 1 つも変わらない（移行成功の補助の印が増えるだけ）
      final after = dump(prefs)
        ..remove(LegacyKeys.schemaVersion)
        ..remove(LegacyKeys.migratedAt);
      expect(after, before);
      expect(prefs.getInt(LegacyKeys.schemaVersion), 2);
    });

    test('公開中の iPhone 版（1.1）から：変身の項目がない保存データも、すべて引き継ぐ', () async {
      final data = v103()
        ..['pet_data'] = jsonEncode({
          'id': 'pet_001',
          'name': 'もちこ',
          'exp': 14,
          'stage': 2,
        });
      SharedPreferences.setMockInitialValues(data);
      final prefs = await SharedPreferences.getInstance();
      final db = await open();
      expect(
        await LegacyMigrator(db, prefs).migrate(),
        MigrationOutcome.migrated,
      );
      final pet = (await GameDbReader.readPet(db.reader))!;
      expect(
        (pet.id, pet.name, pet.exp, pet.stage, pet.form, pet.formUntilDate),
        ('pet_001', 'もちこ', 14, PetStage.stage3, PetForm.normal, null),
      );
      expect(await GameDbReader.readInventory(db.reader), {
        'kinomi': 2,
        'ninjin': 1,
      });
      expect(await GameDbReader.readRewardClaims(db.reader, today), {
        'kinomi',
        'ninjin',
      });
      expect((await GameDbReader.readStreak(db.reader)).currentStreak, 4);
      expect(await GameDbReader.readCumulativeSteps(db.reader), 53000);
    });

    test('Phase 1a から：広告の回数も引き継ぐ（移行した日に回数が戻らない）・控えは残る', () async {
      final prefs = await preparePrefs(phase1a());
      final db = await open();
      await LegacyMigrator(db, prefs).migrate();
      await expectMigrated(db);
      expect(await GameDbReader.readAdRewardCount(db.reader, today), 2);
      expect(prefs.getString('backup_v1_pet_data'), isNotNull);
    });

    test('新規インストール（旧データなし）：初期状態で移行完了', () async {
      final prefs = await preparePrefs();
      final db = await open();
      await LegacyMigrator(db, prefs).migrate();
      final pet = (await GameDbReader.readPet(db.reader))!;
      expect([pet.id, pet.name, pet.exp, pet.stage], ['pet_001', 'ぴよすけ', 0, PetStage.stage1]);
      expect(await GameDbReader.readInventory(db.reader), isEmpty);
      expect(await GameDbReader.readCumulativeSteps(db.reader), 0);
      expect(await GameDbReader.readLastFedAt(db.reader), isNull);
      expect(await db.isMigrated(), isTrue);
    });

    test('前日の受け取り済み・前日の広告回数は今日の分として引き継がない', () async {
      final prefs = await preparePrefs({
        ...phase1a(),
        'reward_state_data': jsonEncode({'date': '2026-12-09', 'claimedRewardIds': ['kinomi']}),
        'rewarded_ad_date': '2026-12-09',
        'rewarded_ad_count': 3,
      });
      final db = await open();
      await LegacyMigrator(db, prefs).migrate();
      expect(await GameDbReader.readRewardClaims(db.reader, today), isEmpty);
      expect(await GameDbReader.readAdRewardCount(db.reader, today), 0);
    });
  });

  group('累計歩数（旧累計とスナップショットを二重に数えない）', () {
    // (説明, スナップショットの日付, 値, 旧累計, 引き継ぐ累計, 今日の分)
    final cases = <(String, String?, Object, Object, int, int)>[
      ('移行当日のスナップショット', today, 3000, 50000, 50000, 3000),
      ('前日のスナップショット', '2026-12-09', 3000, 50000, 53000, 0),
      ('数日前のスナップショット', '2026-12-05', 3000, 50000, 53000, 0),
      ('スナップショットなし', null, 0, 50000, 50000, 0),
      ('旧累計はあるが日付が壊れている', 'abc', 3000, 50000, 50000, 0),
      ('値が壊れている（今日）', today, 'x', 50000, 50000, 0),
      ('日付が未来（端末の時刻が戻っている）', '2026-12-20', 3000, 50000, 50000, 0),
      ('旧累計が壊れている', '2026-12-09', 3000, 'oops', 3000, 0),
    ];
    for (final (name, date, value, lifetime, legacy, todayCounted) in cases) {
      test(name, () async {
        final prefs = await preparePrefs(
            v103(snapshotDate: date, snapshotValue: value, lifetime: lifetime));
        final db = await open();
        await LegacyMigrator(db, prefs).migrate();
        final h = await GameDbReader.readHealthMeta(db.reader);
        expect(h['legacy_lifetime_steps'], legacy);
        expect(h['ledger_start_date'], today);
        expect(await GameDbReader.readCumulativeSteps(db.reader), legacy + todayCounted);
        // 実際の歩数（台帳）・引き継ぎ分・エネルギーの記録を分けて持つ
        final days = await db.reader.query('health.step_days');
        expect(days.length, todayCounted > 0 ? 1 : 0);
        if (todayCounted > 0) {
          expect(days.first['origin'], 'legacy');
          expect(days.first['counted_steps'], todayCounted);
        }
        expect(await GameDbReader.readEnergyTotal(db.reader), legacy + todayCounted);
      });
    }

    /// 旧コードで「次の同期」をしたときの表示と、移行 → 台帳での同期の結果が同じになること
    for (final (name, date, newSteps) in [
      ('今日のスナップショット 3000 → 今日 5000 歩', today, 5000),
      ('今日のスナップショット 3000 → 取り直しても 3000 歩（増えていない）', today, 3000),
      ('前日のスナップショット → 今日 1200 歩', '2026-12-09', 1200),
      ('数日前のスナップショット → 今日 800 歩', '2026-12-05', 800),
    ]) {
      test('移行直後に歩数を同期：$name → 旧コードの表示と同じ', () async {
        final values = v103(snapshotDate: date, snapshotValue: 3000, lifetime: 50000);
        // 旧コード
        final oldPrefs = await preparePrefs(values);
        final repo = GameRepository(LocalDatasource(oldPrefs));
        await repo.updateStepSnapshot(newSteps);
        final oldDisplay = repo.loadTotalSteps(repo.todaySnapshotSteps());
        // 新しい保存（同じ旧データから移行 → 同期）
        final prefs = await preparePrefs(values);
        final db = await open();
        await LegacyMigrator(db, prefs).migrate();
        await applyFetchedStepsForTest(db, today, newSteps);
        expect(await GameDbReader.readCumulativeSteps(db.reader), oldDisplay);
        // 同じ値でもう一度同期しても増えない
        await applyFetchedStepsForTest(db, today, newSteps);
        expect(await GameDbReader.readCumulativeSteps(db.reader), oldDisplay);
      });
    }
  });

  test('移行の途中で 0 時を過ぎても、旧データの読み取りと移行で同じ「今日」を使う', () async {
    final prefs = await preparePrefs(v103(snapshotDate: today, snapshotValue: 3000));
    final db = await open();
    // 時刻を読むたびに 1 秒進む時計：23:59:59 の次に読むと翌日になる
    var t = DateTime(2026, 12, 10, 23, 59, 59);
    AppClock.setForTesting(() {
      final v = t;
      t = t.add(const Duration(seconds: 1));
      return v;
    });
    await LegacyMigrator(db, prefs).migrate();
    final days = await db.reader.query('health.step_days');
    expect(days.single['local_date'], today);
    expect((await GameDbReader.readHealthMeta(db.reader))['ledger_start_date'], today);
    expect(await GameDbReader.readCumulativeSteps(db.reader), 53000);
  });

  group('やり直し・失敗', () {
    test('移行を複数回実行しても、2 回目以降は何もしない（重複・巻き戻りなし）', () async {
      final prefs = await preparePrefs(v103());
      final db = await open();
      await LegacyMigrator(db, prefs).migrate();
      await applyFetchedStepsForTest(db, today, 6000);
      await db.write('play', (w) => w.txn.update('inventory', {'count': 9}, where: "item_id = 'kinomi'"));
      final rev = await db.revision();
      // 旧データが残っていても、移行済みなら読み直さない
      expect(await LegacyMigrator(db, prefs).migrate(), MigrationOutcome.alreadyDone);
      expect(await LegacyMigrator(db, prefs).migrate(), MigrationOutcome.alreadyDone);
      expect(await db.revision(), rev);
      expect((await GameDbReader.readInventory(db.reader))['kinomi'], 9);
      expect(await GameDbReader.readCumulativeSteps(db.reader), 56000);
    });

    for (final point in ['pet', 'inventory', 'streak', 'health', 'verified', 'beforeCommit']) {
      test('移行の途中（$point）で強制終了 → 何も書かれず旧データはそのまま → 次回やり直して成功', () async {
        final prefs = await preparePrefs(phase1a());
        final before = dump(prefs);
        final db = await open();
        GameDatabase.debugCrashAt = 'migrate:$point';
        await expectLater(LegacyMigrator(db, prefs).migrate(), throwsA(isA<SimulatedCrash>()));
        expect(await db.isMigrated(), isFalse);
        expect(await GameDbReader.readPet(db.reader), isNull);
        expect(await GameDbReader.readInventory(db.reader), isEmpty);
        expect(await GameDbReader.readCumulativeSteps(db.reader), 0);
        expect(dump(prefs), before, reason: '旧データ・補助の印は変わらない');
        GameDatabase.debugCrashAt = null;
        await LegacyMigrator(db, prefs).migrate();
        await expectMigrated(db);
        expect(await GameDbReader.readAdRewardCount(db.reader, today), 2);
      });
    }

    test('検証で一致しない → ロールバック（移行完了にしない）', () async {
      final prefs = await preparePrefs(v103());
      final db = await open();
      LegacyMigrator.debugBeforeVerify =
          (t) => t.update('inventory', {'count': 99}, where: "item_id = 'kinomi'");
      await expectLater(LegacyMigrator(db, prefs).migrate(),
          throwsA(isA<MigrationVerificationError>()));
      expect(await db.isMigrated(), isFalse);
      expect(await GameDbReader.readInventory(db.reader), isEmpty);
      expect(prefs.get(LegacyKeys.schemaVersion), isNull);
    });

    test('移行前の DB に何か残っていても使わない（入れ直す）', () async {
      final prefs = await preparePrefs(v103());
      final db = await open();
      await db.write('junk', (w) async {
        await w.txn.insert('pets', GameDbReader.petRow(Pet.defaultPet.copyWith(exp: 99), now: 'x'));
        await w.txn.insert('inventory', {'item_id': 'osakana', 'count': 5});
        await w.txn.insert('health.step_days',
            {'local_date': today, 'steps': 9999, 'counted_steps': 9999, 'status': 'open'});
      });
      await LegacyMigrator(db, prefs).migrate();
      await expectMigrated(db);
      expect(await GameDbReader.readCumulativeSteps(db.reader), 53000);
    });
  });

  group('壊れた旧データ', () {
    test('ペットの JSON が壊れている → 今のアプリと同じ初期値で移行し、元の値は残す', () async {
      final prefs = await preparePrefs({...v103(), 'pet_data': '{broken'});
      final shown = LocalDatasource(prefs).loadPet(); // 今のアプリが表示している値
      final db = await open();
      await LegacyMigrator(db, prefs).migrate();
      final pet = (await GameDbReader.readPet(db.reader))!;
      expect([pet.id, pet.name, pet.exp, pet.stage], [shown.id, shown.name, shown.exp, shown.stage]);
      expect(prefs.getString('pet_data'), '{broken');
      expect(prefs.getString('corrupt_pet_data'), '{broken');
    });

    test('一部だけ読めるペット・もちもの・連続記録 → 読める項目を移す（今のアプリの表示と同じ）', () async {
      final prefs = await preparePrefs({
        ...v103(),
        'pet_data': jsonEncode({'id': 'pet_001', 'name': 'もち', 'exp': '8', 'stage': 1}),
        'inventory_data': jsonEncode([
          {'foodId': 'kinomi', 'count': '3'},
          5,
          {'foodId': 'kinomi', 'count': 1},
        ]),
        'streak_data': jsonEncode({'currentStreak': 5, 'lastSuccessDate': 'x'}),
      });
      final ds = LocalDatasource(prefs);
      final shownPet = ds.loadPet();
      final db = await open();
      await LegacyMigrator(db, prefs).migrate();
      final pet = (await GameDbReader.readPet(db.reader))!;
      expect([pet.name, pet.exp, pet.stage], [shownPet.name, shownPet.exp, shownPet.stage]);
      expect(await GameDbReader.readInventory(db.reader), {'kinomi': 4});
      final s = await GameDbReader.readStreak(db.reader);
      final shown = ds.loadStreak();
      expect([s.currentStreak, s.lastSuccessDate, s.bonusClaimed3, s.bonusClaimed7],
          [shown.currentStreak, shown.lastSuccessDate, shown.bonusClaimed3, shown.bonusClaimed7]);
    });

    test('広告の回数が壊れている → 0 回として移行', () async {
      final prefs = await preparePrefs(
          {...phase1a(), 'rewarded_ad_count': 'two', 'rewarded_ad_date': today});
      final db = await open();
      await LegacyMigrator(db, prefs).migrate();
      expect(await GameDbReader.readAdRewardCount(db.reader, today), 0);
    });
  });

  group('バックアップ・削除', () {
    test('バックアップから復元（ゲーム用 DB と旧データは戻り、健康データ用 DB はない）→ 移行し直さない・二重に数えない',
        () async {
      final prefs = await preparePrefs(v103());
      var db = await open();
      await LegacyMigrator(db, prefs).migrate();
      await db.close();
      // 新しい端末：健康データ用 DB はバックアップの対象外なので存在しない
      for (final s in ['', ...StorageLocations.sidecarSuffixes]) {
        final f = File('${loc.healthDbPath}$s');
        if (f.existsSync()) f.deleteSync();
      }
      db = await open();
      expect(db.healthStatus, HealthDbStatus.createdForExistingGame);
      expect(await LegacyMigrator(db, prefs).migrate(), MigrationOutcome.alreadyDone);
      await expectMigrated(db);
      // 累計（健康データ）は引き継がれない。今日の分は旧端末で数え済みなので、台帳は明日から
      expect(await GameDbReader.readCumulativeSteps(db.reader), 0);
      expect((await GameDbReader.readHealthMeta(db.reader))['ledger_start_date'], '2026-12-11');
    });

    test('旧データの健康データのキーを消す：累計・スナップショットと、その控え・退避だけ', () async {
      final prefs = await preparePrefs({
        ...phase1a(),
        'corrupt_lifetime_steps_total': 'x',
      });
      await LegacyHealthKeys.erase(prefs);
      for (final k in LegacyKeys.healthKeys) {
        expect(prefs.containsKey(k), isFalse, reason: k);
        expect(prefs.containsKey('backup_v1_$k'), isFalse, reason: k);
        expect(prefs.containsKey('corrupt_$k'), isFalse, reason: k);
      }
      expect(prefs.getString('pet_data'), isNotNull);
      expect(prefs.getString('backup_v1_pet_data'), isNotNull);
      expect(prefs.getInt('rewarded_ad_count'), 2);
    });
  });
}
