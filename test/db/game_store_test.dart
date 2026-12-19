import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/app_startup.dart';
import 'package:walk_pet/data/models/pet.dart';
import 'package:walk_pet/data/db/legacy_archive.dart';
import 'package:walk_pet/data/db/legacy_migrator.dart';
import 'package:walk_pet/data/db/storage_bootstrap.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import 'db_test_support.dart';

/// Phase 1b 1b-4：ゲームの処理の SQLite 化（起動・復旧・広告の報酬・整合性・リセット）
void main() {
  late FakeClock clock;
  late StorageLocations loc;
  late FakeHealthRepository health;
  const today = '2026-12-10';

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 10, 10))..install();
    addTearDown(clock.uninstall);
    loc = await tempLocations();
    health = FakeHealthRepository(steps: 0);
  });

  Map<String, Object> legacy() => {
    'pet_data': jsonEncode({
      'id': 'pet_001',
      'name': 'もちこ',
      'exp': 7,
      'stage': 1,
      'form': 0,
    }),
    'inventory_data': jsonEncode([
      {'foodId': 'kinomi', 'count': 2},
    ]),
    'lifetime_steps_total': 50000,
    'daily_step_snapshot_date': '2026-12-09',
    'daily_step_snapshot_value': 3000,
    'backup_v1_lifetime_steps_total': 40000,
    'backup_v1_pet_data': 'old',
    'onboarding_completed': true,
  };

  Future<StartupResult> start(
    SharedPreferences prefs, {
    Future<StorageLocations> Function()? locate,
  }) async {
    final r = await AppStartup.run(
      prefs: prefs,
      factory: testDbFactory,
      locate: locate ?? () async => loc,
    );
    addTearDown(() async {
      try {
        await (r.store as DbGameStore?)?.db.close();
      } catch (_) {}
    });
    return r;
  }

  group('起動（AppStartup）', () {
    test('旧データ → 移行して SQLite で動く。読めたことを確かめてから旧データの健康データのキーを消す（H2）', () async {
      final prefs = await preparePrefs(legacy());
      final r = await start(prefs);
      expect(r.mode, StorageMode.database);
      expect(r.store!.snapshot.pet.name, 'もちこ');
      expect(r.store!.snapshot.totalSteps, 53000);
      for (final k in LegacyKeys.healthKeys) {
        expect(prefs.containsKey(k), isFalse, reason: k);
        expect(prefs.containsKey('backup_v1_$k'), isFalse, reason: k);
      }
      // ゲームデータ・控えは、バックアップの対象外へ移して残す（M1 の「移行した時点のデータで再開」に使う）
      expect(prefs.containsKey('pet_data'), isFalse);
      final kept = await LegacyArchive.at(loc).read();
      expect(kept!['pet_data'], isNotNull);
      expect(kept['backup_v1_pet_data'], 'old');
      expect(prefs.getInt(LegacyKeys.schemaVersion), 2);
    });

    test('保存先（バックアップの対象外のフォルダ）を用意できない：未移行なら旧データで動く・健康データは消さない', () async {
      final prefs = await preparePrefs(legacy());
      final r = await start(
        prefs,
        locate: () async => throw StorageUnavailable('テスト'),
      );
      expect(r.mode, StorageMode.legacy);
      expect(r.store, isNull);
      expect(prefs.getInt('lifetime_steps_total'), 50000);
      expect(File(loc.gameDbPath).existsSync(), isFalse);
    });

    test('保存先を用意できない：移行済みなら復旧の画面（旧データに戻さない）', () async {
      final prefs = await preparePrefs({
        ...legacy(),
        LegacyKeys.schemaVersion: 2,
      });
      final r = await start(
        prefs,
        locate: () async => throw StorageUnavailable('テスト'),
      );
      expect(r.mode, StorageMode.recovery);
      expect(r.canRestartFromLegacy, isFalse);
    });

    test(
      '移行済みなのに DB がない → 復旧の画面。「移行した時点のデータで再開」は確認の後だけ・今のファイルは残す（M1）',
      () async {
        final prefs = await preparePrefs(legacy());
        final first = await start(prefs);
        await first.store!.feed('kinomi');
        await (first.store as DbGameStore).db.close();
        // DB が壊れて読めない状態にする
        final broken = 'broken' * 1000;
        await File(loc.gameDbPath).writeAsString(broken);

        final r = await start(prefs);
        expect(r.mode, StorageMode.recovery);
        expect(r.canRestartFromLegacy, isTrue);
        expect(
          await File(loc.gameDbPath).readAsString(),
          broken,
          reason: '自動では何も変えない',
        );

        await StorageBootstrap.restartFromLegacy(locations: loc, prefs: prefs);
        final again = await start(prefs);
        expect(again.mode, StorageMode.database);
        expect(again.store!.snapshot.pet.exp, 7, reason: '移行した時点のデータ');
        expect(again.store!.snapshot.inventory.single.count, 2);
        final kept = Directory(p.dirname(loc.gameDbPath))
            .listSync()
            .map((e) => p.basename(e.path))
            .where((n) => n.contains('.recovery-'));
        expect(kept, isNotEmpty, reason: '読めなかった DB は消さずに残す');
      },
    );
  });

  group('SQLite の保存（DbGameStore）', () {
    late ProviderContainer c;
    late SharedPreferences prefs;

    setUp(() async {
      prefs = await preparePrefs(legacy());
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    });

    DbGameStore store() => c.read(gameStoreProvider) as DbGameStore;

    test('広告の報酬：同じ視聴の通知が 2 回届いても 1 回だけ。回数も 1 回分', () async {
      final s = store();
      expect(c.read(adRewardsRemainingProvider), 3);
      expect(
        await s.grantAdReward(sessionId: 'ad-1', foodId: 'ninjin'),
        AdGrantResult.granted,
      );
      expect(
        await s.grantAdReward(sessionId: 'ad-1', foodId: 'osakana'),
        AdGrantResult.duplicate,
      );
      expect(
        c.read(inventoryProvider).map((i) => i.foodId),
        containsAll(['kinomi', 'ninjin']),
      );
      expect(
        c.read(inventoryProvider).any((i) => i.foodId == 'osakana'),
        isFalse,
      );
      expect(c.read(adRewardsRemainingProvider), 2);
      // 再起動しても同じ視聴の報酬は渡さない
      await closeDbContainer(c);
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      expect(
        await store().grantAdReward(sessionId: 'ad-1', foodId: 'kinomi'),
        AdGrantResult.duplicate,
      );
      expect(c.read(adRewardsRemainingProvider), 2);
      // 日付が変わると 3 回に戻る
      clock.nextDay();
      await store().reload();
      expect(c.read(adRewardsRemainingProvider), 3);
    });

    test('同時にいくつもの操作 → 画面の状態は最後に保存された内容と同じ・版は戻らない', () async {
      final s = store();
      final seen = <int>[];
      c.listen(gameStateProvider, (_, next) => seen.add(next.revision));
      for (var i = 0; i < 3; i++) {
        await s.debugAddFood('kinomi');
      }
      await Future.wait([
        c.read(gameActionsProvider).feedPet('kinomi'),
        c.read(gameActionsProvider).renamePet('もち'),
        c.read(gameActionsProvider).feedPet('kinomi'),
        s.grantAdReward(sessionId: 'x', foodId: 'ninjin'),
        s.reload(),
        c.read(gameActionsProvider).feedPet('kinomi'),
      ]);
      final shown = c.read(gameStateProvider);
      await s.reload();
      final fresh = c.read(gameStateProvider);
      expect(shown.revision, fresh.revision);
      expect(shown.pet.exp, 10);
      expect(shown.pet.name, 'もち');
      expect(fresh.pet.exp, 10);
      expect(fresh.inventory.firstWhere((i) => i.foodId == 'kinomi').count, 2);
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i], greaterThanOrEqualTo(seen[i - 1]));
      }
    });

    test('データのリセット：初期状態に戻り、再起動しても旧データから復元されない。広告の回数は残る', () async {
      await store().grantAdReward(sessionId: 'a', foodId: 'kinomi');
      await c.read(gameActionsProvider).resetAllData();
      expect(c.read(petProvider).exp, 0);
      expect(c.read(inventoryProvider), isEmpty);
      expect(c.read(totalStepsProvider), 0);
      expect(prefs.containsKey('pet_data'), isFalse);
      expect(prefs.containsKey('backup_v1_pet_data'), isFalse);
      expect(prefs.getBool('onboarding_completed'), isTrue);
      await closeDbContainer(c);
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      expect(c.read(petProvider).exp, 0);
      expect(c.read(adRewardsRemainingProvider), 2);
    });

    test('歩数の記録の削除：歩数と合計だけが消え、ペットは残る。いつから数えているかを出す', () async {
      health.setSuccess(4000);
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      expect(c.read(totalStepsProvider), 57000);
      await c.read(gameActionsProvider).eraseHealthData();
      expect(c.read(totalStepsProvider), 0);
      expect(c.read(petProvider).exp, 7);
      // Phase 2a で変更：歩数が育成エネルギーとしてペットに反映されるようになったため、
      // 今日の分をもう一度数えるとペットが二重に育つ。今日の分を反映済みなら明日から数える
      // （Phase 1b では今日から数え直し、今日の 4,000 歩がもう一度合計に入っていた。報告書73）
      expect(c.read(gameStateProvider).stepsCountedSince, GameDatabase.nextDate(today));
      await c.read(gameActionsProvider).sync(SyncReason.manual);
      expect(c.read(totalStepsProvider), 0);
    });

    test('機種変更・復元（ゲーム用 DB だけ戻る）：ペットは引き継ぎ、合計は数え直す。説明の日付を出す（H1）', () async {
      health.setSuccess(4000);
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      await closeDbContainer(c);
      for (final s in ['', ...StorageLocations.sidecarSuffixes]) {
        final f = File('${loc.healthDbPath}$s');
        if (f.existsSync()) f.deleteSync();
      }
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      expect(c.read(petProvider).name, 'もちこ');
      expect(c.read(totalStepsProvider), 0);
      expect(c.read(gameStateProvider).stepsCountedSince, '2026-12-11');
      // 今日の歩数は前の端末で数え済み → 二重に数えない（再起動なので起動時の同期）
      c.listen(stepProvider, (_, _) {});
      await c.read(gameActionsProvider).sync(SyncReason.launch);
      expect(c.read(totalStepsProvider), 0);
      clock.nextDay();
      health.setSuccess(1200);
      await c.read(gameActionsProvider).sync(SyncReason.manual);
      expect(c.read(totalStepsProvider), 1200);
    });

    test('変身の期限切れ：期限前は書き込まない（同期のたびに版を進めない）・期限後は元に戻す', () async {
      await store().debugSetForm(PetForm.fairy);
      final rev = await store().db.revision();
      expect(await store().expireFormIfNeeded(), isFalse);
      expect(await store().db.revision(), rev);
      clock.advance(const Duration(days: 4));
      expect(await store().expireFormIfNeeded(), isTrue);
      expect(c.read(petProvider).form, PetForm.normal);
    });
  });
}
