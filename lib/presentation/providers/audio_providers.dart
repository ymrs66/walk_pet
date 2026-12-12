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

  /// BGM のオン・オフを自分で選んだことがあるか（開発メニューの表示用）
  bool get bgmChosen => _prefs.containsKey(AudioSettings.keyBgmOn);

  /// はじめて起動した人の設定で鳴らす（開発メニュー。保存しない＝再起動で元に戻る）
  Future<void> previewInitial() async {
    state = AudioSettings.initial;
    await _service.apply(state);
  }

  /// 変えた項目だけを保存する。**保存がない＝まだ自分で選んでいない**ので、
  /// 効果音だけを変えた人の BGM が「オフ」や「オン」で固定されない（Phase 4o）
  Future<void> update(AudioSettings s) async {
    final old = state;
    state = s;
    await _service.apply(s);
    if (s.bgmOn != old.bgmOn) {
      await _prefs.setBool(AudioSettings.keyBgmOn, s.bgmOn);
    }
    if (s.bgmVolume != old.bgmVolume) {
      await _prefs.setDouble(AudioSettings.keyBgmVolume, s.bgmVolume);
    }
    if (s.seOn != old.seOn) {
      await _prefs.setBool(AudioSettings.keySeOn, s.seOn);
    }
    if (s.seVolume != old.seVolume) {
      await _prefs.setDouble(AudioSettings.keySeVolume, s.seVolume);
    }
    final song = s.homeSong;
    if (song == old.homeSong) return;
    song == null
        ? await _prefs.remove(AudioSettings.keyHomeSong)
        : await _prefs.setString(AudioSettings.keyHomeSong, song);
  }
}

/// メイン BGM の音源の候補（前にある物から使う）。
/// 決まりは [MusicCatalog.mainSongs] の 1 か所（画面に種族ごとの条件分岐を書かない）
final mainSongsProvider = Provider<List<String>>(
  (ref) => MusicCatalog.mainSongs(
    speciesId: ref.watch(growthProvider.select((p) => p.speciesId)),
    chosen: ref.watch(audioSettingsProvider.select((s) => s.homeSong)),
    discoveries: ref.watch(discoveriesProvider),
  ),
);

/// メイン BGM として選べる曲：音源が入っていて、もう解放されている物だけ。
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
