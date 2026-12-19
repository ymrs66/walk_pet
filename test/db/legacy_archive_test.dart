import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/app_startup.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/db/legacy_archive.dart';
import 'package:walk_pet/data/db/legacy_migrator.dart';
import 'package:walk_pet/data/db/storage_bootstrap.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/presentation/screens/recovery_screen.dart';

import '../helpers/fake_clock.dart';
import '../helpers/test_harness.dart';
import 'db_test_support.dart';

/// 公開版の保存データの控えを、バックアップされない場所へ移す（報告書 140）
void main() {
  late StorageLocations loc;
  late LegacyArchive archive;

  setUp(() async {
    final clock = FakeClock(DateTime(2026, 12, 10, 10))..install();
    addTearDown(clock.uninstall);
    loc = await tempLocations();
    archive = LegacyArchive.at(loc);
  });

  /// 公開版 1.0.3 の保存データ（控えは、新しい版の初回の起動で作られる）
  Future<SharedPreferences> oldApp() async {
    final prefs = await preparePrefs({
      'pet_data': jsonEncode({
        'id': 'pet_001',
        'name': 'もちこ',
        'exp': 14,
        'stage': 2,
      }),
      'inventory_data': jsonEncode([
        {'foodId': 'kinomi', 'count': 4},
      ]),
      'reward_state_data': jsonEncode({
        'date': '2026-12-10',
        'claimedRewardIds': ['kinomi'],
      }),
      'streak_data': jsonEncode({
        'currentStreak': 4,
        'lastSuccessDate': '2026-12-09',
        'bonusClaimed3': true,
        'bonusClaimed7': false,
      }),
      'last_fed_at': '2026-12-10T08:00:00.000',
      'lifetime_steps_total': 52340,
      'daily_step_snapshot_date': '2026-12-10',
      'daily_step_snapshot_value': 3210,
      'corrupt_inventory_data': '{x',
      'onboarding_completed': true,
    });
    await LocalDatasource(prefs).ensureLegacyBackup();
    return prefs;
  }

  Future<StartupResult> start(SharedPreferences prefs) async {
    final r = await AppStartup.run(
      prefs: prefs,
      factory: testDbFactory,
      locate: () async => loc,
    );
    addTearDown(() async {
      try {
        await (r.store as DbGameStore?)?.db.close();
      } catch (_) {}
    });
    return r;
  }

  Future<void> close(StartupResult r) => (r.store as DbGameStore).db.close();

  List<String> legacyKeys(SharedPreferences prefs) => [
    for (final k in prefs.getKeys())
      if (LocalDatasource.gameDataKeys.contains(k) ||
          k.startsWith('corrupt_') ||
          (k.startsWith('backup_v1_') && k != 'backup_v1_created_at'))
        k,
  ];

  void expectPet(StartupResult r) {
    expect(r.mode, StorageMode.database, reason: r.reason);
    final s = r.store!.snapshot;
    expect((s.pet.name, s.pet.exp), ('もちこ', 14));
    expect(s.inventory.single.count, 4);
    expect(s.streak.currentStreak, 4);
    expect(s.rewardState.claimedRewardIds, ['kinomi']);
  }

  test('更新すると、旧データはバックアップされる場所から消え、対象外のフォルダに残る', () async {
    final prefs = await oldApp();
    expectPet(await start(prefs));
    expect(legacyKeys(prefs), isEmpty);
    expect(prefs.getKeys(), {
      'onboarding_completed',
      LocalDatasource.legacyBackupDoneKey,
      LegacyKeys.schemaVersion,
      LegacyKeys.migratedAt,
    }, reason: '歩いた日の分かる物が残っていない');
    expect(p.dirname(archive.path), p.dirname(loc.healthDbPath));
    final text = await File(archive.path).readAsString();
    final d = jsonDecode(text) as Map<String, Object?>;
    expect(d.keys, containsAll(['pet_data', 'streak_data', 'corrupt_inventory_data']));
    for (final steps in ['52340', '3210', 'lifetime_steps', 'daily_step']) {
      expect(text, isNot(contains(steps)), reason: '歩数はどこにも残さない');
    }
  });

  test('書いた直後・消している途中で終了 → 次の起動で残りを移す。何も失わない', () async {
    final prefs = await oldApp();
    final before = {for (final k in legacyKeys(prefs)) k: prefs.get(k)!};
    await close(await start(prefs));
    final full = await archive.read();

    // 書き終えたが、まだ 1 つも消していない
    await preparePrefs({LegacyKeys.schemaVersion: 2, ...before});
    var now = await SharedPreferences.getInstance();
    final r = await start(now);
    expectPet(r);
    await close(r);
    expect(legacyKeys(now), isEmpty);
    expect(await archive.read(), full);

    // 半分だけ消したところ
    now = await preparePrefs({
      LegacyKeys.schemaVersion: 2,
      'streak_data': before['streak_data']!,
      'backup_v1_pet_data': before['backup_v1_pet_data']!,
    });
    expectPet(await start(now));
    expect(legacyKeys(now), isEmpty);
    expect(await archive.read(), full, reason: '先に移した物も残る');

    // 書いている途中のファイルは使わない
    await File('${archive.path}.tmp').writeAsString('{"pet');
    expect(await archive.read(), full);
  });

  test('移せないときは元を消さず、ゲームは普通に動く。次の起動でやり直す', () async {
    final prefs = await oldApp();
    final block = Directory('${archive.path}.tmp');
    await block.create(recursive: true);
    final r = await start(prefs);
    expectPet(r);
    expect(prefs.getString('pet_data'), isNotNull);
    expect(prefs.getString('backup_v1_streak_data'), isNotNull);
    expect(prefs.containsKey('lifetime_steps_total'), isFalse);
    await close(r);
    await block.delete();
    expectPet(await start(prefs));
    expect(legacyKeys(prefs), isEmpty);
  });

  test('移行の直後に終了して印がなくても、控えを移す前に印を付ける（DB を失っても黙って初めからにしない）', () async {
    final prefs = await oldApp();
    await close(await start(prefs));
    await prefs.remove(LegacyKeys.schemaVersion);
    await close(await start(prefs));
    expect(prefs.getInt(LegacyKeys.schemaVersion), 2);
    await File(loc.gameDbPath).delete();
    await Directory(p.dirname(loc.transferPath!)).create(recursive: true);
    final r = await start(prefs);
    expect(r.mode, StorageMode.recovery);
    expect(r.hasLegacyData, isTrue);
  });

  test('復旧：控えから戻して、移行した時点で再開できる。戻したあとも控えは移し直す', () async {
    final prefs = await oldApp();
    final first = await start(prefs);
    await first.store!.feed('kinomi');
    await close(first);
    await File(loc.gameDbPath).writeAsString('broken' * 1000);
    final r = await start(prefs);
    expect((r.mode, r.hasLegacyData), (StorageMode.recovery, true));
    expect(legacyKeys(prefs), isEmpty, reason: '選ぶまでは何も変えない');

    // 戻したところで終了しても、もう一度選べる
    await archive.restoreTo(prefs);
    expect((await start(prefs)).mode, StorageMode.recovery);

    await StorageBootstrap.restartFromLegacy(locations: loc, prefs: prefs);
    expect(prefs.getString('pet_data'), isNotNull);
    expectPet(await start(prefs));
    expect(legacyKeys(prefs), isEmpty);
    expect(await archive.read(), isNotNull);
  });

  test('控えが壊れている・ない → あると言わない。壊れたファイルも消さない', () async {
    final prefs = await oldApp();
    await close(await start(prefs));
    await File(archive.path).writeAsString('{こわれた');
    await File(loc.gameDbPath).writeAsString('broken' * 1000);
    final r = await start(prefs);
    expect((r.mode, r.hasLegacyData), (StorageMode.recovery, false));
    expect(File(archive.path).existsSync(), isTrue);
  });

  test('データの初期化：控えも消える。2.0 から始めた人には、控えを作らない', () async {
    final prefs = await oldApp();
    final r = await start(prefs);
    await r.store!.resetGameData();
    expect(File(archive.path).existsSync(), isFalse);
    await close(r);

    loc = await tempLocations();
    final fresh = await preparePrefs();
    await LocalDatasource(fresh).ensureLegacyBackup();
    await start(fresh);
    expect(File(LegacyArchive.at(loc).path).existsSync(), isFalse);
  });

  testWidgets('復旧の画面：移行した時点のデータがなければ「新しいたまごから始める」と書く', (tester) async {
    for (final (has, label) in [
      (true, '移行した時点のデータで再開する'),
      (false, '新しいたまごから始める'),
    ]) {
      var pressed = 0;
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: RecoveryScreen(
            onRetry: () async {},
            hasLegacyData: has,
            onRestartFromLegacy: () async => pressed++,
          ),
        ),
      );
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(pressed, 0, reason: '確認してから');
      await tester.tap(find.text(has ? '再開する' : '始める'));
      await tester.pumpAndSettle();
      expect(pressed, 1);
    }
  });
}
