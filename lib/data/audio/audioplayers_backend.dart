import 'package:audioplayers/audioplayers.dart';

import '../../domain/audio/audio_service.dart';

/// audioplayers で鳴らす（Phase 4c）。プレイヤーは最初に鳴らすときに作る
/// （設定がオフのあいだは何も作らない）。
class AudioPlayersBackend implements AudioBackend {
  AudioPlayer? _bgm;
  final _se = <AudioPlayer>[];
  int _next = 0;

  /// SE を同時に鳴らす数
  static const seVoices = 3;

  /// iOS：ambient（消音スイッチに従う・ほかのアプリの音楽と重ねる・止めない）。
  /// Android：音声フォーカスを取らない（ほかのアプリの音楽を止めない）
  static final context = AudioContext(
    iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
    android: const AudioContextAndroid(
      audioFocus: AndroidAudioFocus.none,
      usageType: AndroidUsageType.game,
      contentType: AndroidContentType.music,
    ),
  );

  @override
  Future<void> configure() => AudioPlayer.global.setAudioContext(context);

  AudioPlayer get _bgmPlayer => _bgm ??= AudioPlayer(playerId: 'walkpet_bgm');

  @override
  Future<void> playBgm(
    String path, {
    required bool loop,
    required double volume,
  }) async {
    final p = _bgmPlayer;
    await p.stop();
    await p.setReleaseMode(loop ? ReleaseMode.loop : ReleaseMode.stop);
    await p.setVolume(volume);
    await p.play(AssetSource(path), volume: volume);
  }

  @override
  Future<void> setBgmVolume(double volume) async =>
      _bgm?.setVolume(volume.clamp(0.0, 1.0));

  @override
  Future<void> pauseBgm() async => _bgm?.pause();

  @override
  Future<void> resumeBgm() async => _bgm?.resume();

  @override
  Future<void> stopBgm() async => _bgm?.stop();

  @override
  Future<void> playSe(String path, double volume) async {
    if (_se.length < seVoices) {
      final p = AudioPlayer(playerId: 'walkpet_se_${_se.length}');
      await p.setPlayerMode(PlayerMode.lowLatency);
      await p.setReleaseMode(ReleaseMode.stop);
      _se.add(p);
    }
    final p = _se[_next++ % _se.length];
    await p.stop();
    await p.play(AssetSource(path), volume: volume);
  }

  @override
  Future<void> stopSe() async {
    for (final p in _se) {
      await p.stop();
    }
  }

  @override
  Future<void> dispose() async {
    await _bgm?.dispose();
    for (final p in _se) {
      await p.dispose();
    }
    _bgm = null;
    _se.clear();
  }
}
