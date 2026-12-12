import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/audio/audioplayers_backend.dart';
import '../../domain/audio/audio_catalog.dart';
import '../../domain/audio/audio_service.dart';
import '../../domain/audio/music_catalog.dart';
import 'ad_providers.dart';
import 'growth_providers.dart';
import 'providers.dart';

/// 音を鳴らす部分（テストでは差し替える）
final audioBackendProvider = Provider<AudioBackend>(
  (ref) => AudioPlayersBackend(),
);

/// BGM・SE（Phase 4c）。全画面広告の表示中・バックグラウンドでは止める
final audioServiceProvider = Provider<AudioService>((ref) {
  final service = AudioService(
    backend: ref.watch(audioBackendProvider),
    settings: loadAudioSettings(ref.read(sharedPreferencesProvider)),
  )..attachLifecycle();
  final gate = ref.watch(fullScreenAdGateProvider);
  void onAd() =>
      gate.showing.value ? service.suspend('ad') : service.resume('ad');
  gate.showing.addListener(onAd);
  ref.onDispose(() {
    gate.showing.removeListener(onAd);
    service.detachLifecycle();
    service.dispose();
  });
  return service;
});

/// サウンドの設定（端末に保存する）
final audioSettingsProvider =
    StateNotifierProvider<AudioSettingsController, AudioSettings>(
      (ref) => AudioSettingsController(
        ref.read(sharedPreferencesProvider),
        ref.read(audioServiceProvider),
      ),
    );

AudioSettings loadAudioSettings(SharedPreferences p) => AudioSettings(
  bgmOn: p.getBool(AudioSettings.keyBgmOn) ?? AudioSettings.initial.bgmOn,
  bgmVolume:
      p.getDouble(AudioSettings.keyBgmVolume) ??
      AudioSettings.initial.bgmVolume,
  seOn: p.getBool(AudioSettings.keySeOn) ?? AudioSettings.initial.seOn,
  seVolume:
      p.getDouble(AudioSettings.keySeVolume) ?? AudioSettings.initial.seVolume,
  homeSong: p.getString(AudioSettings.keyHomeSong),
);

class AudioSettingsController extends StateNotifier<AudioSettings> {
  AudioSettingsController(this._prefs, this._service)
    : super(_service.settings);

  final SharedPreferences _prefs;
  final AudioService _service;

  Future<void> update(AudioSettings s) async {
    state = s;
    await _service.apply(s);
    await _prefs.setBool(AudioSettings.keyBgmOn, s.bgmOn);
    await _prefs.setDouble(AudioSettings.keyBgmVolume, s.bgmVolume);
    await _prefs.setBool(AudioSettings.keySeOn, s.seOn);
    await _prefs.setDouble(AudioSettings.keySeVolume, s.seVolume);
    final song = s.homeSong;
    song == null
        ? await _prefs.remove(AudioSettings.keyHomeSong)
        : await _prefs.setString(AudioSettings.keyHomeSong, song);
  }
}

/// ホームでかける音源の候補（前にある物から使う）。夜かどうかは画面が渡す。
/// 決まりは [MusicCatalog.homeSongs] の 1 か所（画面に種族ごとの条件分岐を書かない）
final homeSongsProvider = Provider.family<List<String>, bool>(
  (ref, night) => MusicCatalog.homeSongs(
    speciesId: ref.watch(growthProvider.select((p) => p.speciesId)),
    night: night,
    chosen: ref.watch(audioSettingsProvider.select((s) => s.homeSong)),
    discoveries: ref.watch(discoveriesProvider),
  ),
);

/// ホームの曲として選べる曲：音源が入っていて、もう解放されている物だけ。
/// まだ会っていない種族の曲は、あることも出さない（名前などのネタバレを防ぐ）
final selectableSongsProvider = FutureProvider.autoDispose<List<SongDef>>((
  ref,
) async {
  final found = ref.watch(discoveriesProvider);
  final files = await ref.watch(audioServiceProvider).loadAvailable();
  return [
    for (final s in MusicCatalog.songs)
      if (s.loop && files.containsKey(s.id) && s.unlock.isOpen(found)) s,
  ];
});

/// 効果音を鳴らす（オフ・音源なしなら何もしない）
void playSe(WidgetRef ref, SoundEffect se) =>
    ref.read(audioServiceProvider).play(se);
