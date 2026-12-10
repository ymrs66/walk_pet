import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/game_db_reader.dart';
import 'package:walk_pet/data/db/legacy_migrator.dart';
import 'package:walk_pet/data/db/storage_bootstrap.dart';
import 'package:walk_pet/data/db/storage_locations.dart';

import '../helpers/fake_clock.dart';
import '../helpers/test_harness.dart';
import 'db_test_support.dart';

/// Phase 1b 1b-3：起動時の保存先の判断（報告書63 §5）
void main() {
  late FakeClock clock;
  late StorageLocations loc;

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 10, 10));
    clock.install();
    addTearDown(clock.uninstall);
    loc = await tempLocations();
  });

  Future<SharedPreferences> legacyPrefs([Map<String, Object> extra = const {}]) =>
      preparePrefs({
        'pet_data': jsonEncode({'id': 'pet_001', 'name': 'もちこ', 'exp': 7, 'stage': 1, 'form': 0}),
        'inventory_data': jsonEncode([{'foodId': 'kinomi', 'count': 2}]),
        ...extra,
      });

  Future<BootstrapResult> start(SharedPreferences prefs) async {
    final r = await StorageBootstrap.start(
        factory: testDbFactory, locations: loc, prefs: prefs);
    addTearDown(() async {
      try {
        await r.db?.close();
      } catch (_) {}
    });
    return r;
  }

  group('判断の表', () {
    final cases = <(DbProbe, bool, bool, StorageMode, bool)>[
      // DB の状態, DB で移行済み, 補助の印, 結果, 移行するか
      (DbProbe.readable, true, true, StorageMode.database, false),
      (DbProbe.readable, true, false, StorageMode.database, false),
      (DbProbe.readable, false, false, StorageMode.database, true),
      (DbProbe.readable, false, true, StorageMode.recovery, false),
      (DbProbe.missing, false, false, StorageMode.database, true),
      (DbProbe.missing, false, true, StorageMode.recovery, false),
      (DbProbe.unreadable, false, false, StorageMode.legacy, false),
      (DbProbe.unreadable, false, true, StorageMode.recovery, false),
    ];
    for (final (probe, dbMigrated, flag, mode, migrate) in cases) {
      test('$probe・DB移行済み=$dbMigrated・印=$flag → $mode', () {
        final d = decideStorage(db: probe, dbMigrated: dbMigrated, prefsSaysMigrated: flag);
        expect(d.mode, mode);
        expect(d.migrate, migrate);
      });
    }
  });

  group('起動', () {
    test('はじめて（旧データあり）→ DB を作って移行し、DB で動く', () async {
      final prefs = await legacyPrefs();
      final r = await start(prefs);
      expect(r.mode, StorageMode.database);
      expect(await r.db!.isMigrated(), isTrue);
      expect(await GameDbReader.readInventory(r.db!.reader), {'kinomi': 2});
      expect(prefs.getInt(LegacyKeys.schemaVersion), 2);
    });

    test('2 回目以降 → 移行し直さない', () async {
      final prefs = await legacyPrefs();
      final r1 = await start(prefs);
      await r1.db!.write('play', (w) => w.txn.update('inventory', {'count': 5}));
      await r1.db!.close();
      final r2 = await start(prefs);
      expect(r2.mode, StorageMode.database);
      expect(await GameDbReader.readInventory(r2.db!.reader), {'kinomi': 5});
    });

    test('移行に失敗 → 旧データで動く（旧データは消さない）→ 次回やり直して成功', () async {
      final prefs = await legacyPrefs();
      GameDatabase.debugCrashAt = 'migrate:inventory';
      final r1 = await start(prefs);
      expect(r1.mode, StorageMode.legacy);
      expect(r1.db, isNull);
      expect(prefs.getString('inventory_data'), isNotNull);
      expect(prefs.get(LegacyKeys.schemaVersion), isNull);
      GameDatabase.debugCrashAt = null;
      final r2 = await start(prefs);
      expect(r2.mode, StorageMode.database);
      expect(await GameDbReader.readInventory(r2.db!.reader), {'kinomi': 2});
    });

    test('移行済みの印があるのに DB がない → 復旧の案内（旧データへ戻さない・DB を新しく作らない）', () async {
      final prefs = await legacyPrefs({LegacyKeys.schemaVersion: 2});
      final r = await start(prefs);
      expect(r.mode, StorageMode.recovery);
      expect(File(loc.gameDbPath).existsSync(), isFalse);
    });

    test('未移行で DB が壊れている → 旧データで動く。DB のファイルは消さない', () async {
      final prefs = await legacyPrefs();
      await File(loc.gameDbPath).writeAsString('broken' * 1000);
      final r = await start(prefs);
      expect(r.mode, StorageMode.legacy);
      expect(await File(loc.gameDbPath).readAsString(), 'broken' * 1000);
    });

    test('移行済みの DB が壊れている → 復旧の案内。DB を消さない・初期値で上書きしない', () async {
      final prefs = await legacyPrefs();
      final r1 = await start(prefs);
      await r1.db!.close();
      final bytes = await File(loc.gameDbPath).readAsBytes();
      final broken = [...bytes.take(16).map((b) => b ^ 0xff), ...bytes.skip(16)];
      await File(loc.gameDbPath).writeAsBytes(broken);
      final r2 = await start(prefs);
      expect(r2.mode, StorageMode.recovery);
      expect(await File(loc.gameDbPath).readAsBytes(), broken);
    });

    test('DB が空（移行前の状態）なのに移行済みの印がある → 黙って旧データから移行し直さない', () async {
      final prefs = await legacyPrefs({LegacyKeys.schemaVersion: 2});
      final db = await GameDatabase.open(testDbFactory, loc);
      await db.close();
      final r = await start(prefs);
      expect(r.mode, StorageMode.recovery);
      final again = await GameDatabase.open(testDbFactory, loc);
      expect(await again.isMigrated(), isFalse);
      expect(await GameDbReader.readPet(again.reader), isNull);
      await again.close();
    });
  });
}
