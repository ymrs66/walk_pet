import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/app_startup.dart';
import 'package:walk_pet/data/datasources/local_datasource.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/legacy_migrator.dart';
import 'package:walk_pet/data/db/storage_bootstrap.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/db/transfer_file.dart';
import 'package:walk_pet/data/models/step_state.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/domain/achievements/achievements.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/species.dart';

import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import 'db_test_support.dart';

/// 機種変更の引き継ぎ（Phase 6a 案D、報告書106）
void main() {
  late FakeClock clock;
  late StorageLocations oldPhone;
  late StorageLocations newPhone;

  setUp(() async {
    clock = FakeClock(DateTime(2026, 12, 10, 10))..install();
    addTearDown(clock.uninstall);
    oldPhone = await tempLocations();
    newPhone = await tempLocations();
  });

  Future<StartupResult> start(
    StorageLocations loc, [
    Map<String, Object> prefs = const {},
  ]) async {
    final r = await AppStartup.run(
      prefs: await preparePrefs(prefs),
      factory: testDbFactory,
      locate: () async => loc,
    );
    addTearDown(() async {
      try {
        await (r.store! as DbGameStore).db.close();
      } catch (_) {}
    });
    return r;
  }

  Future<void> walk(DbGameStore s, int steps) async {
    final date = GameDatabase.dateString(clock.now);
    await s.recordSteps(
      StepState(date: date, steps: steps),
      FakeHealthRepository(steps: steps),
    );
    await s.settleWalks(todaySteps: steps, date: date);
  }

  /// 遊んだ端末：歩いて、いろいろ持っている
  Future<DbGameStore> playedPhone() async {
    final s = (await start(oldPhone)).store! as DbGameStore;
    await walk(s, 8765);
    await s.db.write('play', (w) async {
      final t = w.txn;
      await t.update('pets', {
        'nickname': 'もちこ',
        'energy': 47777,
        'growth_stage': 'child',
        'stage': 'stage3',
        'affinity': 37,
      });
      await t.update('meta', {'island_points': 61234});
      await t.insert('island_areas', {
        'area_id': 'forest',
        'unlocked_at': '2026-12-01T08:00:00',
      });
      await t.insert('island_items', {'item_id': 'test_shell', 'count': 4});
      await t.update('streak', {'best_streak': 23, 'rest_tickets': 2});
    });
    return s;
  }

  /// バックアップ：引き継ぎ用のファイルだけが新しい端末に移る
  Future<void> backupAndRestore(DbGameStore s) async {
    await TransferFile(oldPhone.transferPath!).export(s.db);
    final to = File(newPhone.transferPath!);
    await to.parent.create(recursive: true);
    await File(oldPhone.transferPath!).copy(to.path);
  }

  test('ファイルに歩数・連続記録・日ごとの記録・細かい数字が入っていない', () async {
    final s = await playedPhone();
    await TransferFile(oldPhone.transferPath!).export(s.db);
    final text = await File(oldPhone.transferPath!).readAsString();
    for (final exact in ['8765', '47777', '61234']) {
      expect(text, isNot(contains(exact)));
    }
    final d = jsonDecode(text) as Map<String, Object?>;
    // 項目を足したら、報告書106 の表（引き継ぐ物・引き継がない物）も直す
    expect(d.keys.toSet(), {
      'format', 'count_from', 'pets', 'inventory', 'island_items', //
      'special_items', 'discoveries', 'achievements', 'island', 'areas',
      'collectibles', // 思い出の品（Ver.2.1。日付なし。報告書180）
    });
    expect(((d['pets'] as List).first as Map).keys.toSet(), {
      'id', 'species_id', 'nickname', 'growth_stage', 'branch', 'stage_seen', //
      'affinity', 'form', 'form_until', 'last_fed_at', 'is_partner',
      'satiety', 'satiety_at', 'free_since', 'bond_max', 'growth',
      'dream_left', 'dream_miss', // ゆめのちから（0〜15 の回数。報告書180）
    });
    // 47,777 = おとなのエネルギー（20,000〜）の 10 のうち 0。歩数と同じ単位の値は書かない
    expect(((d['pets'] as List).first as Map)['growth'], 30);
    expect(d['island'], 11);
    expect(File('${oldPhone.transferPath}.tmp').existsSync(), isFalse);
  });

  test('新しい端末：ペット・持ち物・図鑑・達成・エリアが戻り、記録は新しく始まる', () async {
    final s = await playedPhone();
    final before = s.snapshot;
    await backupAndRestore(s);
    // iOS：SharedPreferences（移行ずみ・案内ずみの印）も戻る
    final r = await start(newPhone, {
      LegacyKeys.schemaVersion: 2,
      'onboarding_completed': true,
    });
    expect(r.mode, StorageMode.database, reason: r.reason);
    final n = r.store! as DbGameStore;
    final pet = n.snapshot.pets.single;
    expect(pet.name, 'もちこ');
    expect(pet.stage, GrowthStage.child);
    expect(pet.affinity, 37);
    expect(pet.energy, lessThanOrEqualTo(47777));
    expect(pet.energy, greaterThanOrEqualTo(20000));
    expect(pet.branchPending, isTrue, reason: 'すがたを選ぶ前のまま');
    expect(n.snapshot.island.unlocked, contains('forest'));
    expect(n.snapshot.islandItems['test_shell'], 4);
    expect(
      {for (final i in n.snapshot.inventory) i.foodId: i.count},
      {for (final i in before.inventory) i.foodId: i.count},
    );
    expect(n.snapshot.totalSteps, 0);
    expect(n.snapshot.streak.currentStreak, 0);
    expect(n.snapshot.streak.bestStreak, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(TransferFile.noticeKey), isTrue);
    expect(LocalDatasource(prefs).isOnboardingCompleted(), isFalse);
  });

  test('達成のごほうび・歩数を二重に渡さない。次の日からは普通に数える', () async {
    final s = await playedPhone();
    // 判定を走らせて、達成をすべて記録する
    await walk(s, 8765);
    final ids = s.snapshot.achievements.map((a) => a.id).toSet();
    final special = Map.of(s.snapshot.specialItems);
    await backupAndRestore(s);
    final n = (await start(newPhone)).store! as DbGameStore;
    final energy = n.snapshot.pets.single.energy;
    final food = {for (final i in n.snapshot.inventory) i.foodId: i.count};
    await walk(n, 9000); // 同じ日：ヘルスケアには今日の歩数がもうある
    expect(n.snapshot.pets.single.energy, energy);
    expect({for (final i in n.snapshot.inventory) i.foodId: i.count}, food);
    expect(n.snapshot.achievements.map((a) => a.id).toSet(), ids);
    expect(n.snapshot.specialItems, special);
    clock.nextDay();
    await walk(n, 4000);
    expect(n.snapshot.pets.single.energy, energy + 4000);
    expect(n.snapshot.streak.currentStreak, 1);
  });

  test('2 回目の起動では取り込み直さない（いまのデータを上書きしない）', () async {
    await backupAndRestore(await playedPhone());
    final n = (await start(newPhone)).store! as DbGameStore;
    await n.db.write('p', (w) => w.txn.update('pets', {'nickname': 'あたらしい'}));
    await n.db.close();
    final again = (await start(newPhone)).store! as DbGameStore;
    expect(again.snapshot.pets.single.name, 'あたらしい');
  });

  test('取り込みの途中で落ちた → ファイルを残して復旧の画面。次の起動で全部戻る', () async {
    await backupAndRestore(await playedPhone());
    GameDatabase.debugCrashAt = 'importTransfer:pets';
    expect((await start(newPhone)).mode, StorageMode.recovery);
    expect(File(newPhone.transferPath!).existsSync(), isTrue);
    GameDatabase.debugCrashAt = null;
    final n = (await start(newPhone)).store! as DbGameStore;
    expect(n.snapshot.pets.single.name, 'もちこ');
    expect(n.snapshot.islandItems['test_shell'], 4);
  });

  test('壊れたファイル → 使わずに新しく始める。新しすぎる版 → 消さずに復旧の画面', () async {
    final f = File(newPhone.transferPath!);
    await f.parent.create(recursive: true);
    await f.writeAsString('{"format":99,"pets":[]}');
    expect((await start(newPhone)).mode, StorageMode.recovery);
    expect(f.existsSync(), isTrue);
    await f.writeAsString('{"format":1,"pets":[{"grow');
    final r = await start(newPhone);
    expect(r.mode, StorageMode.database);
    expect((r.store! as DbGameStore).snapshot.pets, hasLength(1));
  });

  test('ふだんの端末（DB がある）では、ファイルがあっても読まない', () async {
    final s = await playedPhone();
    await s.db.close();
    await File(oldPhone.transferPath!).parent.create(recursive: true);
    await File(oldPhone.transferPath!).writeAsString('{"format":99}');
    final r = await start(oldPhone);
    expect(r.mode, StorageMode.database);
    expect((r.store! as DbGameStore).snapshot.totalSteps, 8765);
  });

  test('ファイルが壊れていても、いまのデータは 1 バイトも変えない・旧データにも戻さない', () async {
    final s = await playedPhone();
    await s.db.close();
    final game = File(oldPhone.gameDbPath);
    final before = await game.readAsBytes();
    final f = File(oldPhone.transferPath!);
    await f.parent.create(recursive: true);
    for (final broken in ['', 'こわれた', '{"format":1,"pets":[{}]}', '[]']) {
      await f.writeAsString(broken);
      final r = await StorageBootstrap.start(
        factory: testDbFactory,
        locations: oldPhone,
        prefs: await preparePrefs({LegacyKeys.schemaVersion: 2}),
      );
      expect(r.mode, StorageMode.database);
      await r.db!.close();
      expect(await game.readAsBytes(), before, reason: broken);
    }
  });

  test('データベースが読めないときも、引き継ぎファイルで上書きしない', () async {
    await backupAndRestore(await playedPhone());
    final game = File(newPhone.gameDbPath);
    await game.writeAsString('これはデータベースではない' * 100);
    final before = await game.readAsBytes();
    final r = await start(newPhone, {LegacyKeys.schemaVersion: 2});
    expect(r.mode, StorageMode.recovery);
    expect(await game.readAsBytes(), before);
  });

  test(
    '効きはじめたどうぐは戻さず（くり返し得をしない）、まだ効いていない物だけ 1 個に戻す。未受け取りの島のおみやげも入れる（受け取りずみは入れない）',
    () async {
      final s = await playedPhone();
      final special = Map.of(s.snapshot.specialItems);
      await s.db.write('p', (w) async {
        final t = w.txn;
        // 今日の分は実際の探索と重なるので、昔の日付で入れる
        for (final (day, claimed) in [
          ('2026-12-01', null),
          ('2026-12-02', 'x'),
        ]) {
          await t.insert('island_finds', {
            'local_date': day,
            'slot': 0,
            'area_id': 'meadow',
            'pet_id': 'pet_001',
            'pet_name': 'もちこ',
            'species_id': 'x',
            'material_id': 'find_shell',
            'count': 3,
            'gift_item': 'gift_x',
            'story': 's',
            'created_at': day,
            'claimed_at': claimed,
          });
        }
        for (final (item, used, ended) in [
          ('tool_new', 0, null),
          ('tool_on', 4321, null),
          ('tool_done', 4321, 'x'),
        ]) {
          await t.insert('item_boosts', {
            'item_id': item,
            'effect': item,
            'start_date': '2026-12-09',
            'total': 5000,
            'used': used,
            'rate': 50,
            'started_at': 'x',
            'ended_at': ended,
          });
        }
      });
      final d = (await s.db.read(TransferFile.build)).value!;
      expect((d['island_items'] as Map)['find_shell'], 3);
      expect(d['special_items'], {...special, 'gift_x': 1, 'tool_new': 1});
      expect(jsonEncode(d), isNot(contains('4321')));
    },
  );

  test('おおまかな値：増えない・段階が下がらない・分岐待ちのまま', () {
    for (final g in [
      GrowthConfig.slow,
      for (final s in SpeciesCatalog.released) s.growth,
    ]) {
      final written = <int>{};
      for (final v in [
        0, 1, 999, 1000, 2999, 3000, 4999, 5000, 6999, 7000, 19999, 20000, //
        29999, 30000, 119999, 120000, 299999, 300000, 399999, 400000, 1234567,
      ]) {
        final c = CoarseProgress.energyOf(CoarseProgress.growthLevel(v, g), g);
        expect(c, lessThanOrEqualTo(v));
        expect(g.byEnergy(c), g.byEnergy(v), reason: '$v');
        expect(GrowthRules.stars(c, g), GrowthRules.stars(v, g), reason: '$v');
      }
      // 同じ段階の中では、3,000 歩より細かくは書かない
      for (var v = 0; v < g.adult; v += 100) {
        written.add(
          CoarseProgress.energyOf(CoarseProgress.growthLevel(v, g), g),
        );
      }
      final marks = {g.baby, g.child, g.adult};
      final list = written.toList()..sort();
      for (var i = 1; i < list.length; i++) {
        if (marks.contains(list[i])) continue;
        // 3,000 ÷ 10 段階の端数の分だけ、わずかに小さくなることがある
        expect(
          list[i] - list[i - 1],
          greaterThanOrEqualTo(2700),
          reason: '$list',
        );
      }
    }
    for (final v in [0, 49999, 50000, 123456, 999999, 1000000, 5000000]) {
      final c = CoarseProgress.islandPointsOf(CoarseProgress.islandLevel(v));
      expect(c, lessThanOrEqualTo(v));
    }
    expect(
      CoarseProgress.islandPointsOf(CoarseProgress.islandLevel(5000000)),
      1000000,
    );
    // たまごの進みは書かない（1 日の歩数に近い値になり得るため）
    expect(CoarseProgress.growthLevel(999, GrowthConfig.of('sanpodori')), 0);
  });

  test('形式 2（前の目もり）のファイル：育った分が減らず、足りている子は進む', () async {
    final s = await playedPhone();
    await TransferFile(oldPhone.transferPath!).export(s.db);
    final d =
        jsonDecode(await File(oldPhone.transferPath!).readAsString())
            as Map<String, Object?>;
    expect(d['format'], 3);
    // こども（30,000〜120,000）の 10 のうち 5 = 75,000
    d['format'] = 2;
    ((d['pets'] as List).single as Map<String, Object?>)['growth'] = 25;
    final to = File(newPhone.transferPath!);
    await to.parent.create(recursive: true);
    await to.writeAsString(jsonEncode(d));
    final n = (await start(newPhone)).store! as DbGameStore;
    final pet = n.snapshot.pets.single;
    expect((pet.energy, pet.stage), (75000, GrowthStage.child));
    expect(pet.branchPending, isTrue);
  });

  test('TestFlight 18〜24 が書いたファイル（形式 1）も、そのまま引き継げる', () async {
    final s = await playedPhone();
    await TransferFile(oldPhone.transferPath!).export(s.db);
    final d =
        jsonDecode(await File(oldPhone.transferPath!).readAsString())
            as Map<String, Object?>;
    final pet = (d['pets'] as List).single as Map<String, Object?>;
    pet
      ..remove('growth')
      ..['energy'] = 39000
      ..['created_at'] = '2026-12-01T09:00:00.000';
    d
      ..['format'] = 1
      ..['island_points'] = 60000
      ..remove('island');
    final to = File(newPhone.transferPath!);
    await to.parent.create(recursive: true);
    await to.writeAsString(jsonEncode(d));
    final n = (await start(newPhone)).store! as DbGameStore;
    expect(n.snapshot.pets.single.energy, 39000);
    expect(n.snapshot.pets.single.createdAt, '2026-12-01T09:00:00.000');
    expect(n.snapshot.island.points, 60000);
  });

  // 前の版（しきい値が全種族 3,000／30,000／120,000／300,000）のファイルを、いまの版で復元する
  for (final format in [1, 2]) {
    test('形式 $format の総当たり：退化・すがたの変化・二重の進化やごほうびがない', () async {
      const old = GrowthConfig.slow;
      final pets = <Map<String, Object?>>[
        for (final sp in SpeciesCatalog.released)
          for (final (stage, branch, energy) in [
            (GrowthStage.egg, null, 2999),
            (GrowthStage.baby, null, 3000),
            (GrowthStage.baby, null, 8400),
            (GrowthStage.baby, null, 29999),
            (GrowthStage.child, null, 30000),
            (GrowthStage.child, null, 119999),
            (GrowthStage.child, null, 130000), // すがたを選ぶ前
            for (final b in sp.branches) ...[
              (GrowthStage.adult, b.id, 120000),
              (GrowthStage.adult, b.id, 299999),
              (GrowthStage.light, b.id, 523456),
            ],
          ])
            {
              'id': '${sp.id}_${stage.name}_${branch}_$energy',
              'species_id': sp.id,
              'nickname': 'ぴよ',
              'growth_stage': stage.name,
              'branch': branch,
              'stage_seen': stage.name,
              'affinity': 42,
              'form': 'normal',
              'form_until': null,
              'last_fed_at': null,
              'is_partner': 0,
              'satiety': 80.0,
              'satiety_at': '2026-12-10T00:00:00.000Z',
              'free_since': null,
              'bond_max': 0,
              if (format == 1) ...{
                'energy': energy,
                'created_at': '2026-12-01T09:00:00.000',
              } else
                'growth': CoarseProgress.growthLevel(energy, old),
            },
      ];
      pets.first['is_partner'] = 1;
      final energyIn = {
        for (final p in pets)
          p['id'] as String: format == 1
              ? p['energy'] as int
              : CoarseProgress.energyOf(p['growth'] as int, old),
      };

      final s = await playedPhone();
      await walk(s, 8765);
      await TransferFile(oldPhone.transferPath!).export(s.db);
      final d =
          jsonDecode(await File(oldPhone.transferPath!).readAsString())
              as Map<String, Object?>;
      d
        ..['format'] = format
        ..['pets'] = pets;
      if (format == 1) {
        d
          ..['island_points'] = 60000
          ..remove('island');
      }
      final to = File(newPhone.transferPath!);
      await to.parent.create(recursive: true);
      await to.writeAsString(jsonEncode(d));

      var n = (await start(newPhone)).store! as DbGameStore;
      final food = {for (final i in n.snapshot.inventory) i.foodId: i.count};
      expect(n.snapshot.specialItems, d['special_items']);
      expect(food, d['inventory']);

      Map<String, Object?> state(DbGameStore st) => {
        for (final p in st.snapshot.pets)
          p.id: (p.stage, p.branch, p.energy, p.stageSeen, p.affinity),
      };
      final first = state(n);
      expect(first, hasLength(pets.length));
      for (final src in pets) {
        final p = n.snapshot.pets.singleWhere((x) => x.id == src['id']);
        final was = GrowthStage.values.byName(src['growth_stage'] as String);
        final g = p.growth;
        expect(p.stage.index, greaterThanOrEqualTo(was.index), reason: p.id);
        expect(p.branch, src['branch'], reason: 'すがたは変わらない ${p.id}');
        expect(p.energy, energyIn[p.id], reason: p.id);
        // 進むのは、いまの条件に足りている子だけ。選ぶ前の子は、こどもで待つ
        final enough = g.byEnergy(p.energy);
        final expected = p.branch == null && enough.index > 2
            ? GrowthStage.child
            : enough;
        expect(p.stage, expected, reason: p.id);
        expect(p.evolutionPending, p.stage != was, reason: p.id);
        if (was.index >= GrowthStage.adult.index) expect(p.stage, was);
      }

      // ファイルにある達成は、もう一度もらえない。初めて満たした達成だけ、1 回ずつもらう
      final had = (d['achievements'] as Map<String, Object?>).keys.toSet();
      expect(had, isNotEmpty);
      await walk(n, 9000);
      final done = n.snapshot.achievements.map((a) => a.id).toSet();
      final special = Map.of(n.snapshot.specialItems);
      final want = Map<String, int>.from(d['special_items'] as Map);
      for (final id in done.difference(had)) {
        final gift = Achievements.all.singleWhere((a) => a.id == id).reward;
        if (gift != null) want[gift] = (want[gift] ?? 0) + 1;
      }
      expect(special, want);

      // 開き直し・同じ日の同期をくり返しても、もう一度進んだり、もらえたりしない
      for (var i = 0; i < 2; i++) {
        await walk(n, 9000);
        await n.db.close();
        n = (await start(newPhone)).store! as DbGameStore;
        expect(state(n), first);
        expect(n.snapshot.specialItems, special);
        expect({for (final i in n.snapshot.inventory) i.foodId: i.count}, food);
        expect(n.snapshot.achievements.map((a) => a.id).toSet(), done);
      }

      // いまの版（形式 3）で書き直して、もう一度移しても同じ段階
      final third = await tempLocations();
      await TransferFile(newPhone.transferPath!).export(n.db);
      final again = File(third.transferPath!);
      await again.parent.create(recursive: true);
      await File(newPhone.transferPath!).copy(again.path);
      expect(
        (jsonDecode(await again.readAsString()) as Map)['format'],
        TransferFile.format,
      );
      final m = (await start(third)).store! as DbGameStore;
      for (final p in m.snapshot.pets) {
        final q = n.snapshot.pets.singleWhere((x) => x.id == p.id);
        expect(
          (p.stage, p.branch, p.stageSeen),
          (q.stage, q.branch, q.stageSeen),
        );
        expect(p.energy, lessThanOrEqualTo(q.energy));
        expect(p.branchPending, q.branchPending);
      }
    });
  }

  for (final name in ['format1_testflight24', 'format2_f815fd9']) {
    test('前の版が書いた本物のファイル（$name）を復元する', () async {
      final to = File(newPhone.transferPath!);
      await to.parent.create(recursive: true);
      await File('test/fixtures/transfer/$name.json').copy(to.path);
      final d = jsonDecode(await to.readAsString()) as Map<String, Object?>;
      var n = (await start(newPhone)).store! as DbGameStore;

      for (final sp in ['sanpodori', 'ashipo', 'arukinoko']) {
        final b = SpeciesCatalog.byId(sp).branches;
        // 元の歩数 → 復元後の段階・すがた・選ぶのを待っているか
        for (final (was, branch, energy, stage, pending) in [
          ('egg', null, 2500, null, false),
          ('baby', null, 4000, GrowthStage.baby, false),
          ('baby', null, 12000, GrowthStage.child, false),
          ('child', null, 45000, GrowthStage.child, true),
          ('child', null, 125000, GrowthStage.child, true),
          ('adult', b.first.id, 120000, GrowthStage.adult, false),
          ('adult', b.last.id, 250000, GrowthStage.adult, false),
          ('light', b.last.id, 410000, GrowthStage.light, false),
        ]) {
          final id = '${sp}_${was}_${branch}_$energy';
          final p = n.snapshot.pets.singleWhere((x) => x.id == id);
          // 形式 2 はたまごの進みを書かない（たまごのまま）。形式 1 は足りていれば生まれる
          final want =
              stage ?? (d['format'] == 1 ? GrowthStage.baby : GrowthStage.egg);
          expect((p.stage, p.branch), (want, branch), reason: id);
          expect(p.branchPending, pending, reason: id);
          expect(p.stageSeen.name, was, reason: id);
        }
      }

      // ごほうび・持ち物は、ファイルのとおり。何度開いても、歩いた日を同期しても増えない
      for (var i = 0; i < 3; i++) {
        await walk(n, 9000);
        expect(n.snapshot.specialItems, d['special_items']);
        expect({
          for (final x in n.snapshot.inventory) x.foodId: x.count,
        }, d['inventory']);
        expect({
          for (final a in n.snapshot.achievements) a.id,
        }, (d['achievements'] as Map).keys.toSet());
        await n.db.close();
        n = (await start(newPhone)).store! as DbGameStore;
      }
    });
  }

  test('ペットが何匹いても、並び順が変わらない', () async {
    final s = await playedPhone();
    await s.db.write('more', (w) async {
      final row = {...(await w.txn.query('pets')).single}
        ..['id'] = 'a_second'
        ..['nickname'] = 'ふたりめ'
        ..['is_partner'] = 0
        ..['created_at'] = '2026-12-10T11:00:00.000';
      await w.txn.insert('pets', row);
    });
    await backupAndRestore(s);
    final n = (await start(newPhone)).store! as DbGameStore;
    final rows = await n.db.read((t) => t.query('pets', orderBy: 'created_at'));
    expect([for (final r in rows.value) r['nickname']], ['もちこ', 'ふたりめ']);
  });

  test('Android の 2 つの設定は、引き継ぎ用のフォルダだけを入れる', () {
    const dir = 'android/app/src/main';
    final include = RegExp(r'<include domain="(\w+)" path="([^"]+)" />');
    List<String> includes(String f) => [
      for (final m in include.allMatches(
        File('$dir/res/xml/$f').readAsStringSync(),
      ))
        '${m[1]}:${m[2]}',
    ];
    expect(includes('data_extraction_rules.xml'), [
      'file:transfer/',
      'file:transfer/',
    ]);
    expect(includes('backup_rules.xml'), ['file:transfer/']);
    final rules = File(
      '$dir/res/xml/data_extraction_rules.xml',
    ).readAsStringSync();
    expect(
      rules,
      allOf(contains('<cloud-backup>'), contains('<device-transfer>')),
    );
    expect(
      File('$dir/AndroidManifest.xml').readAsStringSync(),
      allOf(
        contains('@xml/data_extraction_rules'),
        contains('@xml/backup_rules'),
      ),
    );
  });
}
