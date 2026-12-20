import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../domain/audio/audio_service.dart';

/// audioplayers で鳴らす（Phase 4c）。プレイヤーは最初に鳴らすときに作る
/// （設定がオフのあいだは何も作らない）。
class AudioPlayersBackend implements AudioBackend {
  AudioPlayer? _bgm;
  final _se = <AudioPlayer>[];
  int _next = 0;

  /// SE を同時に鳴らす数
  static const seVoices = 3;

  /// iOS の「優先権を返す・割り込みを知る」だけの橋渡し（AppDelegate）。
  /// Android は「イヤホンが外れた」の知らせだけ（MainActivity）
  static const channel = MethodChannel('com.ymdev.walk_pet/audio');

  static bool get _android => defaultTargetPlatform == TargetPlatform.android;

  /// 音の扱い。どちらも iOS の消音スイッチに従う。
  ///
  /// - [exclusive]（BGM）：ほかのアプリの音楽と重ねない。
  ///   iOS は soloAmbient、Android は音声フォーカスを取る（取れなければ鳴らない）
  /// - それ以外（効果音だけ）：ほかのアプリの音楽と重ねる。
  ///   iOS は ambient、Android は音声フォーカスを取らない
  ///
  /// iOS の設定はアプリ全体で 1 つ、Android はプレイヤーごと
  static AudioContext contextFor({required bool exclusive}) => AudioContext(
    iOS: AudioContextIOS(
      category: exclusive
          ? AVAudioSessionCategory.soloAmbient
          : AVAudioSessionCategory.ambient,
    ),
    android: AudioContextAndroid(
      audioFocus: exclusive ? AndroidAudioFocus.gain : AndroidAudioFocus.none,
      usageType: AndroidUsageType.game,
      contentType: AndroidContentType.music,
    ),
  );

  bool _configured = false;

  /// [releaseFocus] で止めた所（Android。続きから鳴らすため）
  Duration? _resumeAt;

  @override
  void listenInterruptions(void Function({required bool began}) onChange) {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'interruption') {
        onChange(began: call.arguments == true);
      }
    });
  }

  @override
  Future<void> configure({required bool exclusive}) async {
    // Android は最初の 1 回だけ（効果音の初期値）。BGM のプレイヤーは作るときに決める
    if (_android && _configured) return;
    _configured = true;
    await AudioPlayer.global.setAudioContext(
      contextFor(exclusive: exclusive && !_android),
    );
  }

  Future<AudioPlayer> _bgmPlayer() async {
    if (_bgm case final p?) return p;
    final p = _bgm = AudioPlayer(playerId: 'walkpet_bgm');
    if (_android) await p.setAudioContext(contextFor(exclusive: true));
    return p;
  }

  @override
  Future<void> playBgm(
    String path, {
    required bool loop,
    required double volume,
  }) async {
    final p = await _bgmPlayer();
    _resumeAt = null;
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
  Future<void> resumeBgm() async {
    final p = _bgm;
    if (p == null) return;
    if (_resumeAt case final at?) {
      _resumeAt = null;
      try {
        await p.seek(at).timeout(const Duration(seconds: 1));
      } catch (_) {
        // 戻せなければ、最初から鳴らす
      }
    }
    await p.resume();
  }

  @override
  Future<void> releaseFocus() async {
    if (!_android) {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await channel.invokeMethod<void>('release');
      }
      return;
    }
    // Android：pause では優先権を持ったまま。stop で返し、止めた所を覚えておく
    final p = _bgm;
    if (p == null || p.state != PlayerState.paused) return;
    _resumeAt = await p.getCurrentPosition();
    await p.stop();
  }

  @override
  Future<void> stopBgm() async {
    _resumeAt = null;
    await _bgm?.stop();
  }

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
