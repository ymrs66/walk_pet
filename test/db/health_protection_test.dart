import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:walk_pet/app_startup.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/db/storage_bootstrap.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/models/step_state.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/legacy_game_store.dart';
import 'package:walk_pet/domain/services/rewarded_ad_limiter.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import 'db_test_support.dart';

/// 健康データの保護（Phase 1b の残り。報告書67 の後の指示）
void main() {
  late FakeClock clock;
  const today = '2026-12-10';

  setUp(() {
    clock = FakeClock(DateTime(2026, 12, 10, 10))..install();
    addTearDown(clock.uninstall);
  });

  group('旧データのまま動く場合（バックアップの対象外の場所を用意できない）', () {
    test('新しい歩数を SharedPreferences に保存しない。今日の歩数は表示に使う。旧データの値は残す', () async {
      final prefs = await preparePrefs({
        'lifetime_steps_total': 50000,
        'daily_step_snapshot_date': '2026-12-09',
        'daily_step_snapshot_value': 3000,
      });
      final ds = LocalDatasource(prefs);
      final store = LegacyGameStore(
        ds,
        RewardedAdLimiter(prefs),
        storesStepHistory: false,
      );
      final health = FakeHealthRepository(steps: 4000);
      await store.recordSteps(
        const StepState(date: today, steps: 4000),
        health,
      );
      expect(store.snapshot.totalSteps, 54000);
      expect(prefs.getInt('lifetime_steps_total'), 50000);
      expect(prefs.getString('daily_step_snapshot_date'), '2026-12-09');
      expect(prefs.getInt('daily_step_snapshot_value'), 3000);
      // 取得に失敗しても、表示中の今日の歩数は残す
      await store.recordSteps(
        const StepState(date: today, steps: 0, loadFailed: true),
        health,
      );
      expect(store.snapshot.totalSteps, 54000);
      // 次の日はメモリの値を使わない
      clock.nextDay();
      await store.reload();
      expect(store.snapshot.totalSteps, 50000);
    });

    test('Phase 1a と同じ保存（テスト用の既定）は従来どおり保存する', () async {
      final prefs = await preparePrefs({'lifetime_steps_total': 100});
      final store = LegacyGameStore(
        LocalDatasource(prefs),
        RewardedAdLimiter(prefs),
      );
      await store.recordSteps(
        const StepState(date: today, steps: 500),
        FakeHealthRepository(),
      );
      expect(prefs.getString('daily_step_snapshot_date'), today);
    });
  });

  group('健康データの古い控え', () {
    late StorageLocations loc;
    setUp(() async => loc = await tempLocations());

    Future<DbGameStore> open(prefs) async {
      final r = await AppStartup.run(
        prefs: prefs,
        factory: testDbFactory,
        locate: () async => loc,
      );
      expect(r.mode, StorageMode.database);
      final s = r.store as DbGameStore;
      addTearDown(() async {
        try {
          await s.db.close();
        } catch (_) {}
      });
      return s;
    }

    List<String> files() => Directory(
      p.dirname(loc.healthDbPath),
    ).listSync().map((e) => p.basename(e.path)).toList();

    Future<void> makeCopies() async {
      final base = loc.healthDbPath;
      await File('$base.setaside-1').writeAsString('old');
      await File('$base.setaside-1-journal').writeAsString('old');
      await File('$base.recovery-2').writeAsString('old');
      await File('$base.recovery-2-journal').writeAsString('old');
    }

    test('歩数の記録の削除：脇に置いた控え・復旧用に残した控えも消す', () async {
      final prefs = await preparePrefs();
      final s = await open(prefs);
      await makeCopies();
      await s.eraseHealthData();
      final left = files();
      expect(
        left.where((n) => n.contains('.setaside-') || n.contains('.recovery-')),
        isEmpty,
      );
      expect(left, contains(p.basename(loc.healthDbPath)));
    });

    test('データのリセット：健康データの古い控えも消す。ゲームの DB の復旧用の控えは消さない', () async {
      final prefs = await preparePrefs();
      final s = await open(prefs);
      await makeCopies();
      final gameCopy = File('${loc.gameDbPath}.recovery-2');
      await gameCopy.writeAsString('game');
      await s.resetGameData();
      expect(
        files().where(
          (n) => n.contains('.setaside-') || n.contains('.recovery-'),
        ),
        isEmpty,
      );
      expect(gameCopy.existsSync(), isTrue, reason: 'ゲームの DB に健康データは入っていない');
    });

    test('復旧の画面で残した控えは、バックアップの対象外のフォルダに置かれる', () async {
      final prefs = await preparePrefs();
      final s = await open(prefs);
      await s.db.close();
      await StorageBootstrap.restartFromLegacy(locations: loc, prefs: prefs);
      final copies = files().where(
        (n) => n.startsWith('${p.basename(loc.healthDbPath)}.recovery-'),
      );
      expect(copies, isNotEmpty);
      expect(p.dirname(loc.healthDbPath), isNot(p.dirname(loc.gameDbPath)));
    });
  });
}
