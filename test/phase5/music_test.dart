// Phase 5d：種族ごとのメインテーマと、ホームの曲の設定（報告書 105）
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:walk_pet/domain/audio/audio_catalog.dart';
import 'package:walk_pet/domain/audio/audio_service.dart';
import 'package:walk_pet/domain/audio/music_catalog.dart';
import 'package:walk_pet/domain/pets/growth.dart';
import 'package:walk_pet/domain/pets/species.dart';
import 'package:walk_pet/presentation/providers/ad_providers.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/growth_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';
import 'package:walk_pet/presentation/screens/game/game_home_shell.dart';
import 'package:walk_pet/presentation/widgets/pet2/day_background.dart';
import 'package:walk_pet/presentation/widgets/sound_settings_sheet.dart';

import '../helpers/fake_health_repository.dart';
import '../helpers/test_harness.dart';
import '../phase4/audio_service_test.dart' show FakeAudioBackend;

const _base = ['assets/audio/bgm_home.m4a', 'assets/audio/bgm_island.m4a'];

PetGrowth _pet(String species) => PetGrowth(
  id: species,
  speciesId: species,
  name: species,
  stage: GrowthStage.adult,
  branch: null,
  energy: 90000,
  affinity: 33,
  stageSeen: GrowthStage.adult,
  isPartner: true,
  form: 'normal',
  createdAt: '2026-12-01',
);

void main() {
  late FakeAudioBackend backend;
  setUp(() => backend = FakeAudioBackend());
  List<String> played() => [
    for (final l in backend.log)
      if (l.startsWith('playBgm')) l.split(' ')[1].split('/').last,
  ];

  group('曲の一覧', () {
    test('ID は重ならず、どの種族にもテーマが 1 つ決まる。種族の曲は迎えるまで解放しない', () {
      final ids = [for (final s in MusicCatalog.songs) s.id];
      expect(ids.toSet().length, ids.length);
      for (final sp in SpeciesCatalog.all) {
        final themes = MusicCatalog.songs.where(
          (s) => s.species.contains(sp.id),
        );
        expect(themes, hasLength(1), reason: sp.id);
        final t = themes.single;
        if (sp.id == 'sanpodori') {
          expect(t.id, MusicCatalog.common);
        } else {
          expect(t.id, 'bgm_${sp.id}');
          expect(t.unlock.isOpen(const {}), isFalse);
          expect(t.unlock.isOpen({DiscoveryKey.species(sp.id)}), isTrue);
        }
      }
    });

    test('おまかせ：夜の曲 → 種族のテーマ → 共通。好きな曲は、時間帯・種族より先', () {
      List<String> songs(String sp, {bool night = false, String? chosen}) =>
          MusicCatalog.homeSongs(
            speciesId: sp,
            night: night,
            chosen: chosen,
            discoveries: {DiscoveryKey.species('ashipo')},
          );
      expect(songs('sanpodori'), ['bgm_home']);
      expect(songs('ashipo'), ['bgm_ashipo', 'bgm_home']);
      expect(songs('ashipo', night: true), [
        'bgm_home_night',
        'bgm_ashipo',
        'bgm_home',
      ]);
      expect(
        songs('sanpodori', night: true, chosen: 'bgm_island').first,
        'bgm_island',
      );
      // まだ会っていない種族の曲・一覧にない曲・ジングルは、選んであっても使わない
      for (final bad in ['bgm_fairy', 'なし', 'bgm_evolve']) {
        expect(songs('sanpodori', chosen: bad), ['bgm_home'], reason: bad);
      }
    });
  });

  test('専用の音源があれば使い、なければ共通の曲。使う音源が同じなら鳴らし直さない', () async {
    final a = AudioService(
      backend: backend,
      settings: const AudioSettings(bgmOn: true),
      listAssets: () async => [..._base, 'assets/audio/bgm_ashipo.m4a'],
      fade: Duration.zero,
    );
    Future<void> home(String sp, {bool night = false}) => a.setScene(
      BgmTrack.home,
      prefer: MusicCatalog.homeSongs(speciesId: sp, night: night),
    );
    await home('sanpodori');
    await home('arukinoko'); // 専用の音源がない → 共通のまま
    await home('arukinoko', night: true); // 夜の曲がない → いまの曲のまま
    expect(played(), ['bgm_home.m4a']);
    await home('ashipo');
    await home('ashipo', night: true);
    await home('sanpodori');
    expect(played(), ['bgm_home.m4a', 'bgm_ashipo.m4a', 'bgm_home.m4a']);
  });

  group('画面', () {
    late SharedPreferences prefs;
    final partner = StateProvider<PetGrowth>((ref) => _pet('sanpodori'));
    final found = StateProvider<Set<String>>(
      (ref) => {
        for (final s in ['sanpodori', 'ashipo']) DiscoveryKey.species(s),
      },
    );

    ProviderContainer container(List<String> assets) {
      final c = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          healthRepositoryProvider.overrideWithValue(FakeHealthRepository()),
          growthProvider.overrideWith((ref) => ref.watch(partner)),
          petsProvider.overrideWith((ref) => [ref.watch(partner)]),
          growthSupportedProvider.overrideWithValue(true),
          discoveriesProvider.overrideWith((ref) => ref.watch(found)),
          boostsProvider.overrideWithValue(const []),
          dayPhaseOverrideProvider.overrideWith((ref) => DayPhase.day),
          audioBackendProvider.overrideWithValue(backend),
          audioServiceProvider.overrideWith((ref) {
            final s = AudioService(
              backend: backend,
              settings: loadAudioSettings(prefs),
              listAssets: () async => assets,
              fade: Duration.zero,
            );
            final gate = ref.watch(fullScreenAdGateProvider);
            gate.showing.addListener(
              () => gate.showing.value ? s.suspend('ad') : s.resume('ad'),
            );
            return s;
          }),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> show(WidgetTester t, ProviderContainer c, Widget home) async {
      await t.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(home: home),
        ),
      );
      await settle(t);
    }

    Widget shell() => GameHomeShell(
      adsReady: false,
      onWatchRewarded: () async {},
      onShowSouvenirs: () async {},
      onRequestPermission: () async {},
    );

    testWidgets('パートナー交代・島・図鑑・好きな曲・広告を通して、決まりどおりに切り替わる', (t) async {
      prefs = await preparePrefs({AudioSettings.keyBgmOn: true});
      final c = container([..._base, 'assets/audio/bgm_ashipo.m4a']);
      await show(t, c, shell());
      expect(played(), ['bgm_home.m4a']);

      c.read(partner.notifier).state = _pet('ashipo');
      await settle(t);
      expect(played().last, 'bgm_ashipo.m4a');

      await t.tap(find.text('しま'));
      await settle(t);
      expect(played().last, 'bgm_island.m4a');
      final n = played().length;
      for (final tab in ['図鑑', 'もちもの', 'きろく']) {
        await t.tap(find.text(tab).last);
        await settle(t);
      }
      expect(played().length, n, reason: '前の曲を続ける');
      expect(backend.bgm, 'audio/bgm_island.m4a');
      await t.tap(find.text('ホーム'));
      await settle(t);
      expect(played().last, 'bgm_ashipo.m4a');

      // 好きな曲にすると、交代しても変わらない
      final set = c.read(audioSettingsProvider.notifier);
      await set.update(c.read(audioSettingsProvider).withHomeSong('bgm_home'));
      await settle(t);
      expect(played().last, 'bgm_home.m4a');
      final m = played().length;
      c.read(partner.notifier).state = _pet('arukinoko');
      await settle(t);
      c.read(partner.notifier).state = _pet('ashipo');
      c.read(dayPhaseOverrideProvider.notifier).state = DayPhase.night;
      await settle(t);
      expect(played().length, m);

      // 広告の間に設定を変えても鳴らず、終わったら変えた曲になる
      final gate = c.read(fullScreenAdGateProvider)..tryAcquire();
      await settle(t);
      expect(backend.bgmSounding, isFalse);
      await set.update(c.read(audioSettingsProvider).withHomeSong(null));
      await settle(t);
      expect(backend.bgmSounding, isFalse);
      gate.release();
      await settle(t);
      expect(backend.bgmSounding, isTrue);
      expect(backend.bgm, 'audio/bgm_ashipo.m4a');
    });

    testWidgets('設定：入っている・解放ずみの曲だけ。選んだ曲は次の起動でも同じ。ほかの設定は変えない', (t) async {
      prefs = await preparePrefs({AudioSettings.keyBgmVolume: 0.4});
      final assets = [
        ..._base,
        'assets/audio/bgm_ashipo.m4a',
        'assets/audio/bgm_fairy.m4a',
      ];
      final c = container(assets);
      await show(t, c, const Scaffold(body: SoundSettingsSheet()));
      expect(find.text('キャラクターにおまかせ'), findsOneWidget);
      expect(find.text('Sunny Meadow Friends'), findsOneWidget);
      expect(find.text('Island Discovery'), findsOneWidget);
      expect(find.text('あしぽのテーマ'), findsOneWidget);
      // まだ会っていない種族の曲は、ヒントも出さない
      expect(find.textContaining('妖精'), findsNothing);
      expect(find.byKey(const Key('home-song-bgm_fairy')), findsNothing);
      // 音源がない曲・ジングルも出さない
      expect(find.byKey(const Key('home-song-bgm_home_night')), findsNothing);
      expect(find.byKey(const Key('home-song-bgm_evolve')), findsNothing);

      await t.tap(find.text('Island Discovery'));
      await settle(t);
      expect(c.read(audioSettingsProvider).homeSong, 'bgm_island');
      final s = loadAudioSettings(prefs);
      expect(s.homeSong, 'bgm_island');
      expect((s.bgmOn, s.bgmVolume, s.seOn), (false, 0.4, false));
      // 音量を変えても、選んだ曲は消えない
      await c
          .read(audioSettingsProvider.notifier)
          .update(s.copyWith(bgmVolume: 0.5, bgmOn: true));
      expect(loadAudioSettings(prefs).homeSong, 'bgm_island');
      await t.tap(find.text('キャラクターにおまかせ'));
      await settle(t);
      expect(loadAudioSettings(prefs).homeSong, isNull);
    });

    testWidgets('小さい画面・文字 2 倍でもはみ出さない。音源が 1 つもなくても動く', (t) async {
      prefs = await preparePrefs({AudioSettings.keyBgmOn: true});
      final c = container(const []);
      await t.binding.setSurfaceSize(const Size(320, 568));
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2),
              ),
              child: const Scaffold(body: SoundSettingsSheet()),
            ),
          ),
        ),
      );
      await settle(t);
      expect(t.takeException(), isNull);
      expect(find.byType(RadioListTile<String>), findsOneWidget);
      await show(t, c, shell());
      expect(t.takeException(), isNull);
      expect(played(), isEmpty);
    });
  });

  test('最初の設定：BGM・効果音はオフのまま、ホームの曲はおまかせ', () {
    expect(AudioSettings.initial.bgmOn, isFalse);
    expect(AudioSettings.initial.seOn, isFalse);
    expect(AudioSettings.initial.homeSong, isNull);
  });
}
