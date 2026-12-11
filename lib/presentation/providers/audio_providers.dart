import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/audio/audioplayers_backend.dart';
import '../../domain/audio/audio_catalog.dart';
import '../../domain/audio/audio_service.dart';
import 'ad_providers.dart';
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
  }
}

/// 効果音を鳴らす（オフ・音源なしなら何もしない）
void playSe(WidgetRef ref, SoundEffect se) =>
    ref.read(audioServiceProvider).play(se);
