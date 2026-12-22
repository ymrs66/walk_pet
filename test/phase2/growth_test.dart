// Phase 2a：歩数の育成エネルギー・成長段階・分岐・なかよし度・移行。
// Phase 2b：複数のペット・パートナーの交代・図鑑の発見の記録。
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/data/db/db_schema.dart';
import 'package:walk_pet/data/db/game_database.dart';
import 'package:walk_pet/data/db/storage_locations.dart';
import 'package:walk_pet/data/store/db_game_store.dart';
import 'package:walk_pet/data/store/game_store.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/domain/services/step_sync_coordinator.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../db/db_test_support.dart';
import '../helpers/fake_clock.dart';
import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';

void main() {
  group('成長の決まり（純粋な関数）', () {
    final c = GrowthConfig.of('sanpodori');

    test('しきい値の境目：公開する 3 種族。累積で数える', () {
      for (final (id, baby, child, adult) in [
        ('sanpodori', 1000, 5000, 20000),
        ('ashipo', 1000, 6000, 25000),
        ('arukinoko', 1000, 7000, 30000),
      ]) {
        final c = GrowthConfig.of(id);
        for (final (energy, stage) in [
          (0, GrowthStage.egg),
          (baby - 1, GrowthStage.egg),
          (baby, GrowthStage.baby),
          (child - 1, GrowthStage.baby),
          (child, GrowthStage.child),
          (adult - 1, GrowthStage.child),
          (adult, GrowthStage.adult),
          (299999, GrowthStage.adult),
          (300000, GrowthStage.light),
        ]) {
          expect(c.byEnergy(energy), stage, reason: '$id $energy');
        }
        expect(GrowthRules.stars(399999, c), 0);
        expect(GrowthRules.stars(400000, c), 1, reason: 'ひかりの後 100,000 ごとに ★');
      }
    });

    test('種族ごとに変えられる：4 万・6 万・12 万の子も、数値を決めるだけで育つ', () {
      for (final adult in [40000, 60000, 120000]) {
        final hard = GrowthConfig(baby: 3000, child: 12000, adult: adult);
        GrowthStage at(int energy, String? branch) => GrowthRules.advance(
          current: GrowthStage.egg,
          energy: energy,
          branch: branch,
          config: hard,
        );
        expect(at(adult - 1, 'a'), GrowthStage.child);
        expect(at(adult, 'a'), GrowthStage.adult);
        expect(at(adult, null), GrowthStage.child, reason: '選ぶまで待つ');
      }
      // まだ公開していない種族は、前の値のまま
      for (final s in SpeciesCatalog.all) {
        if (!s.released) expect(s.growth.adult, 120000, reason: s.id);
      }
    });

    test('下がらない・分岐を選ぶまではこどもで待つ（エネルギーは失われない）', () {
      expect(
        GrowthRules.advance(
          current: GrowthStage.adult,
          energy: 10,
          branch: 'genki',
          config: c,
        ),
        GrowthStage.adult,
      );
      expect(
        GrowthRules.advance(
          current: GrowthStage.baby,
          energy: 500000,
          branch: null,
          config: c,
        ),
        GrowthStage.child,
      );
      expect(
        GrowthRules.branchPending(GrowthStage.child, 20000, null, config: c),
        isTrue,
      );
      expect(
        GrowthRules.branchPending(GrowthStage.child, 19999, null, config: c),
        isFalse,
      );
      expect(
        GrowthRules.advance(
          current: GrowthStage.child,
          energy: 500000,
          branch: 'tabi',
          config: c,
        ),
        GrowthStage.light,
      );
    });

    test('旧 EXP の段階 → 新しい段階（stage3 はおとなの げんきどり）', () {
      expect(GrowthRules.fromLegacyStage('stage1').stage, GrowthStage.egg);
      expect(GrowthRules.fromLegacyStage('stage2').stage, GrowthStage.baby);
      final s3 = GrowthRules.fromLegacyStage('stage3');
      expect((s3.stage, s3.branch), (GrowthStage.adult, 'genki'));
    });

    test('なかよし度のハート', () {
      expect(Affinity.hearts(0), 0);
      expect(Affinity.hearts(5), 1);
      expect(Affinity.hearts(100), 5);
      expect(Affinity.toNext(100), isNull);
    });
  });

  group('SQLite：育成エネルギー・段階・分岐', () {
    late FakeClock clock;
    late FakeHealthRepository health;
    late SharedPreferences prefs;
    late StorageLocations loc;
    late ProviderContainer c;

    GameStore store() => c.read(gameStoreProvider);
    GameDatabase db() => (store() as DbGameStore).db;
    PetGrowth growth() => store().snapshot.growth;
    Future<HomeSyncResult> sync() =>
        c.read(gameActionsProvider).sync(SyncReason.launch);
    Future<int> grantSum(String source) async =>
        (await db().reader.rawQuery(
              'SELECT COALESCE(SUM(amount), 0) AS n FROM health.energy_grants WHERE source = ?',
              [source],
            )).first['n']
            as int;

    Future<void> launch([Map<String, Object>? values]) async {
      if (values != null) {
        prefs = await preparePrefs(values);
        loc = await tempLocations();
      } else {
        await closeDbContainer(c);
      }
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
    }

    setUp(() async {
      clock = FakeClock(DateTime(2026, 12, 9, 9))..install();
      addTearDown(clock.uninstall);
      health = FakeHealthRepository(steps: 0);
    });

    test('新しく始めた：たまごから。歩いた分だけ育ち、同期をくり返しても二重に足さない', () async {
      await launch({});
      expect(growth().stage, GrowthStage.egg);
      expect(growth().energy, 0);
      health.setSuccess(3500);
      await sync();
      await sync();
      await sync();
      expect(growth().energy, 3500);
      expect(growth().stage, GrowthStage.baby);
      expect(growth().evolutionPending, isTrue, reason: '進化の演出がまだ');
      await store().markEvolutionSeen(growth().id);
      expect(growth().evolutionPending, isFalse);
      health.setSuccess(4000);
      await sync();
      expect(growth().energy, 4000, reason: '増えた 500 歩だけ足す');
      await launch();
      await sync();
      expect(growth().energy, 4000, reason: '再起動しても二重に足さない');
    });

    test('図鑑：新しく始めた最初のたまご・リセット後のたまごも種族が「発見」になる', () async {
      // 開発用データで、育てたさんぽどりが図鑑で「？？？」のままだった不具合の確認
      await launch({});
      final species = growth().speciesId;
      expect(
        store().snapshot.discoveries,
        containsAll([
          DiscoveryKey.species(species),
          DiscoveryKey.stage(species, GrowthStage.egg, null),
        ]),
      );
      await store().resetGameData();
      expect(
        store().snapshot.discoveries,
        contains(DiscoveryKey.species(growth().speciesId)),
        reason: 'リセットで図鑑も消えるが、いまのたまごは入る',
      );
      health.setSuccess(3500);
      await sync();
      expect(
        store().snapshot.discoveries,
        contains(DiscoveryKey.stage(species, GrowthStage.baby, null)),
      );
    });

    test('旧データ（stage3・累計 50,000 歩）からの移行：おとな・げんきどり、足りない分は補填。'
        '何度開いても増えない', () async {
      await launch({
        'onboarding_completed': true,
        'pet_data': jsonEncode({
          'id': 'pet_001',
          'name': 'もちこ',
          'exp': 14,
          'stage': 2,
        }),
        'lifetime_steps_total': 50000,
      });
      final g = growth();
      expect((g.stage, g.branch), (GrowthStage.adult, 'genki'));
      expect(g.energy, 50000, reason: '旧累計のまま（おとなの 20,000 をこえている）');
      expect(g.affinity, 14, reason: '旧 EXP をなかよし度に引き継ぐ');
      expect(g.evolutionPending, isFalse, reason: '旧データで見ていた段階は演出しない');
      expect(await grantSum('legacy'), 50000);
      expect(await grantSum('compensation'), 0);
      await launch();
      await sync();
      await launch();
      expect(growth().energy, 50000, reason: '二重に足さない');
      expect(store().snapshot.pet.stage.name, 'stage3', reason: '旧ホーム用の段階もそろう');
    });

    test('旧データ（たまご・累計 40,000 歩）：歩いた分でこどもまで進み、演出する', () async {
      await launch({
        'onboarding_completed': true,
        'pet_data': jsonEncode({
          'id': 'pet_001',
          'name': 'ぴよ',
          'exp': 2,
          'stage': 0,
        }),
        'lifetime_steps_total': 40000,
      });
      expect(growth().stage, GrowthStage.child);
      expect(growth().stageSeen, GrowthStage.egg);
      expect(growth().energy, 40000);
      expect(await grantSum('compensation'), 0);
    });

    test('おとなの分岐：選ぶまでこどものまま貯まる。選んだら進み、二度は選べない', () async {
      await launch({});
      await store().debugAddEnergy(150000);
      expect(growth().stage, GrowthStage.child);
      expect(growth().branchPending, isTrue);
      expect(growth().energy, 150000);
      expect(await store().chooseBranch(growth().id, 'tabi'), isTrue);
      expect((growth().stage, growth().branch), (GrowthStage.adult, 'tabi'));
      expect(await store().chooseBranch(growth().id, 'genki'), isFalse);
      expect(growth().branch, 'tabi');
      final d = store().snapshot.discoveries;
      expect(d, contains('sanpodori/adult/tabi'));
      expect(
        d,
        isNot(contains('sanpodori/adult/genki')),
        reason: '選ばなかった分岐は未発見',
      );
    });

    test('エネルギーが足りないうちは分岐を選べない', () async {
      await launch({});
      await store().debugAddEnergy(19999);
      expect(await store().chooseBranch(growth().id, 'genki'), isFalse);
      expect(growth().branch, isNull);
      await store().debugAddEnergy(1);
      expect(await store().chooseBranch(growth().id, 'genki'), isTrue);
    });

    test('健康データを削除しても（機種変更と同じ）、ペットの成長は残る。取り直しで二重にしない', () async {
      await launch({});
      health.setSuccess(5000);
      await sync();
      expect(growth().energy, 5000);
      await store().eraseHealthData();
      expect(growth().energy, 5000);
      expect(growth().stage, GrowthStage.child);
      await sync();
      expect(
        growth().energy,
        5000,
        reason: '今日の分は反映済み → 台帳は明日から。今日の歩数を二重に足さない',
      );
    });

    test('ふれあいは 1 日 3 回まで。次の日はまた増える', () async {
      await launch({});
      final results = [for (var i = 0; i < 5; i++) await store().touchPet()];
      expect(results, [true, true, true, false, false]);
      expect(growth().affinity, 3);
      clock.nextDay();
      await store().reload();
      expect(await store().touchPet(), isTrue);
      expect(growth().affinity, 4);
    });

    test('ごはんはなかよし度を増やす（広告の食材も同じ）。歩数の台帳には入らない', () async {
      await launch({});
      // たまごは食べないので、生まれた子で（Ver.2.1）
      await store().debugSetGrowth(GrowthStage.baby, null);
      await store().debugAddFood('osakana');
      await store().feed('osakana');
      expect(growth().affinity, 5);
      expect(
        await (store() as DbGameStore).db.rawDatabase.rawQuery(
          'SELECT * FROM ${DbSchema.healthAlias}.energy_grants',
        ),
        isEmpty,
      );
    });

    test('食材の好み（Phase 4）：だいすきは +1、ちょっとにがては -1（最低 +1）。下がらない', () async {
      await launch({});
      // 最初の子はさんぽどり：きのみ＝だいすき、にんじん＝ちょっとにがて、おさかな＝ふつう
      expect(growth().speciesId, 'sanpodori');
      // たまごは食べないので、生まれた子で（Ver.2.1）
      await store().debugSetGrowth(GrowthStage.baby, null);
      await store().debugSetSatiety(20);
      await store().debugAddFood('kinomi');
      await store().debugAddFood('ninjin');
      await store().debugAddFood('osakana');
      await store().feed('kinomi');
      expect(growth().affinity, 2, reason: 'きのみ 1 + だいすき 1');
      await store().feed('ninjin');
      expect(growth().affinity, 4, reason: 'にんじん 3 - にがて 1');
      await store().feed('osakana');
      expect(growth().affinity, 9, reason: 'おさかな 5（ふつう）');
    });

    test('ごはんで変身したら図鑑の「ゆめのすがた」に記録', () async {
      await launch({});
      // たまごは食べないので、生まれた子で（Ver.2.1）
      await store().debugSetGrowth(GrowthStage.baby, null);
      await store().debugAddFood('mystery_berry');
      final ok = await store().feed('mystery_berry');
      expect(ok, isTrue);
      expect(
        store().snapshot.discoveries.where((k) => k.startsWith('form/')),
        hasLength(1),
      );
    });

    test('複数のペット：おとなになるまで新しいたまごは迎えられない。'
        '迎えた後の歩数は新しいパートナーに入る', () async {
      await launch({});
      final first = growth().id;
      expect(await store().adoptEgg('ashipo', 'てくた'), isNull);
      await store().debugSetGrowth(GrowthStage.adult, 'genki');
      final egg = await store().adoptEgg('ashipo', 'てくた');
      expect(egg, isNotNull);
      expect(growth().id, egg);
      expect(growth().speciesId, 'ashipo');
      expect(store().snapshot.pets, hasLength(2));
      final firstEnergy = store().snapshot.pets
          .firstWhere((p) => p.id == first)
          .energy;
      health.setSuccess(3200);
      await sync();
      expect(growth().energy, 3200);
      expect(
        store().snapshot.pets.firstWhere((p) => p.id == first).energy,
        firstEnergy,
        reason: '前のパートナーには入らない',
      );
      // 前のパートナーに戻す：戻した後の歩数だけ前のパートナーへ
      expect(await store().setPartner(first), isTrue);
      health.setSuccess(4000);
      await sync();
      expect(growth().id, first);
      expect(growth().energy, firstEnergy + 800);
      expect(
        store().snapshot.discoveries,
        containsAll(['species/ashipo', 'ashipo/egg/base']),
      );
    });

    test('新しいたまご：育成途中の子が 1 匹でもいれば迎えられない。'
        'おとなへのパートナー交代は自由', () async {
      await launch({});
      final first = growth().id;
      await store().debugSetGrowth(GrowthStage.adult, 'genki');
      final egg = await store().adoptEgg('ashipo', 'てくた');
      expect(egg, isNotNull);
      // おとなのぴよすけをパートナーに戻しても、たまごのてくたがいる間は迎えない
      expect(await store().setPartner(first), isTrue);
      expect(growth().grownUp, isTrue);
      expect(await store().adoptEgg('arukinoko', 'きのた'), isNull);
      expect(store().snapshot.pets, hasLength(2));
      // てくたがおとなになったら迎えられる
      expect(await store().setPartner(egg!), isTrue);
      await store().debugSetGrowth(GrowthStage.adult, 'kake');
      expect(await store().setPartner(first), isTrue, reason: 'おとな同士は自由に交代');
      expect(await store().adoptEgg('arukinoko', 'きのた'), isNotNull);
      expect(store().snapshot.pets, hasLength(3));
    });

    test('パートナー交代の前：歩数を読めなければ false（画面で確認してから替える）', () async {
      await launch({});
      health.setSuccess(1000);
      await sync();
      expect(
        await c.read(gameActionsProvider).syncBeforePartnerChange(),
        isTrue,
      );
      health.setFailure();
      clock.advance(const Duration(minutes: 1)); // 30 秒の省略を越える
      expect(
        await c.read(gameActionsProvider).syncBeforePartnerChange(),
        isFalse,
      );
    });

    test('ひかりと ★：おとなから 300,000 でひかり（演出あり）、その後 100,000 ごとに ★', () async {
      await launch({});
      await store().debugSetGrowth(GrowthStage.adult, 'genki');
      await store().markEvolutionSeen(growth().id);
      final base = growth().energy;
      await store().debugAddEnergy(300000 - base - 1);
      expect(growth().stage, GrowthStage.adult);
      expect(growth().nextThreshold, 300000);
      await store().debugAddEnergy(1);
      expect(growth().stage, GrowthStage.light);
      expect(growth().evolutionPending, isTrue, reason: 'ひかりの演出を出す');
      expect(growth().branch, 'genki', reason: '分岐は引き継ぐ');
      await store().markEvolutionSeen(growth().id);
      expect(growth().stars, 0);
      expect(growth().nextThreshold, 400000);
      await store().debugAddEnergy(100000);
      expect(growth().stars, 1);
      expect(growth().stage, GrowthStage.light);
      expect(growth().evolutionPending, isFalse, reason: '★ は段階ではない');
      expect(growth().nextThreshold, 500000);
      expect(
        store().snapshot.discoveries,
        contains(DiscoveryKey.stage('sanpodori', GrowthStage.light, 'genki')),
      );
    });

    test('段階は下がらない：設定で段階が先に進んでいてもエネルギーの反映で戻らない', () async {
      await launch({});
      await store().debugSetGrowth(GrowthStage.light, 'genki');
      await db().write('lower', (w) async {
        await w.txn.rawUpdate('UPDATE pets SET energy = 10');
      });
      health.setSuccess(100);
      await sync();
      expect(growth().stage, GrowthStage.light);
    });

    test('DB 版 2（Phase 1c）・健康データ用 DB 版 1 から上げる：歩数の記録は二重に足さない', () async {
      await launch({});
      health.setSuccess(2000);
      await sync();
      // Phase 1c の形に戻す（新しい列を消し、版を下げる）
      await closeDbContainer(c);
      final raw = await testDbFactory.openDatabase(loc.gameDbPath);
      await raw.execute('ATTACH DATABASE ? AS health', [loc.healthDbPath]);
      for (final col in [
        'growth_stage',
        'branch',
        'energy',
        'affinity',
        'stage_seen',
        'touch_date',
        'touch_count',
        // 版 7（Phase 4e・なでたときの機嫌）の列も消す（版 7 を足したので）
        'pat_streak',
        'pat_at',
        'sulk_date',
        // 版 9（Phase 4m・満腹度）
        'satiety',
        'satiety_at',
        // 版 9（Phase 4n・島で自由に暮らす）
        'free_since',
        // 版 10（Phase 4o・寝起きと満腹のときの食べかた）
        'woke_at',
        'awake_at',
        'full_tries',
        'full_at',
        // 版 11（Phase 6-3・最高の相棒）
        'bond_max',
      ]) {
        await raw.execute('ALTER TABLE pets DROP COLUMN $col');
      }
      // 版 12 からあとの分（版 15 は island_finds にも列を足すので、表を消す前に）
      await dropGameV12(raw);
      await raw.execute('DROP TABLE discoveries');
      // 版 4・5（島）の分も消して、版 2 の DB にそろえる（版 4・5 を足したので）
      await raw.execute('DROP TABLE island_areas');
      await raw.execute('DROP TABLE island_finds');
      // 版 6（Phase 4d・特殊アイテム）の分も消す（版 6 を足したので）
      await raw.execute('DROP TABLE special_items');
      await raw.execute('DROP TABLE item_boosts');
      await raw.execute('DROP TABLE boost_grants');
      // 版 8（Phase 4f・達成記録）の表も消す（版 8 を足したので）
      await raw.execute('DROP TABLE achievements');
      await raw.execute('DROP TABLE island_items');
      await raw.execute('ALTER TABLE meta DROP COLUMN island_points');
      await raw.execute('ALTER TABLE health.energy_grants DROP COLUMN applied');
      await raw.execute('PRAGMA health.user_version = 1');
      await raw.execute('PRAGMA main.user_version = 2');
      await raw.close();
      c = await createDbContainer(prefs: prefs, health: health, locations: loc);
      c.listen(stepProvider, (_, _) {});
      expect(growth().energy, 2000, reason: 'それまでの歩数の記録を 1 回だけ反映');
      await sync();
      await launch();
      await sync();
      expect(growth().energy, 2000);
      expect(growth().stage, GrowthStage.baby);
    });
  });
}
