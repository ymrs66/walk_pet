import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'audio_catalog.dart';

/// 音を鳴らす部分（実機は audioplayers。テストでは差し替える）
abstract class AudioBackend {
  /// 音の扱いを決める。[exclusive] なら、ほかのアプリの音楽と重ねない（BGM を鳴らすとき）。
  /// そうでなければ重ねる（効果音だけのとき）。どちらも iOS の消音スイッチに従う
  Future<void> configure({required bool exclusive});

  /// 着信・ほかのアプリの再生・イヤホンが外れたことを知らせてもらう
  /// （began：止める。began でない：OS が「再開してよい」と言った）
  void listenInterruptions(void Function({required bool began}) onChange);
  Future<void> playBgm(
    String path, {
    required bool loop,
    required double volume,
  });
  Future<void> setBgmVolume(double volume);
  Future<void> pauseBgm();
  Future<void> resumeBgm();
  Future<void> stopBgm();

  /// 音の優先権を OS に返す（BGM を止めた後に呼ぶ。ほかのアプリの再生は始めさせない）
  Future<void> releaseFocus();
  Future<void> playSe(String path, double volume);
  Future<void> stopSe();
  Future<void> dispose();
}

/// BGM・SE の再生（Phase 4c。報告書 85）。
///
/// - BGM は 1 曲だけ。切り替えはフェードアウト → フェードイン。ループする。
/// - 止める理由（全画面広告・バックグラウンド・割り込み）が 1 つでもあれば一時停止し、
///   すべてなくなったら再開する。
/// - BGM はほかのアプリの音楽と重ねない。BGM を止めたとき・アプリを離れたときは、
///   音の優先権を OS に返す（広告の間は、すぐ戻るので持ったまま）。効果音だけなら重ねる。
/// - 設定（オン・オフ・音量）は [apply] で変える。最初は BGM だけオン。
/// - 音源がない・再生に失敗した → 鳴らさないだけ（ゲームは止めない）。
/// - 画面は「いまの曲」を [setScene] で伝えるだけ（曲を直接は鳴らさない）。
///   タブ・画面の行き来では曲を変えない（Phase 4o）。
class AudioService with WidgetsBindingObserver {
  AudioService({
    required AudioBackend backend,
    AudioSettings settings = AudioSettings.initial,
    Future<Iterable<String>> Function()? listAssets,
    this.fade = const Duration(milliseconds: 600),
    this.seThrottle = const Duration(milliseconds: 100),
    DateTime Function()? now,
  }) : _backend = backend,
       _settings = settings,
       _listAssets = listAssets ?? _bundleAssets,
       _now = now ?? DateTime.now {
    backend.listenInterruptions(_onInterruption);
  }

  final AudioBackend _backend;
  final Future<Iterable<String>> Function() _listAssets;
  final DateTime Function() _now;

  /// 曲の切り替え・再開のフェードの長さ（0 ならすぐ）
  final Duration fade;

  /// 同じ SE をこの間隔より短く続けて鳴らさない（連打対策）
  final Duration seThrottle;

  AudioSettings _settings;
  AudioSettings get settings => _settings;

  Map<String, String>? _available;
  bool _configured = false;

  /// 音の優先権を OS に返したか
  bool _released = false;
  BgmTrack? _scene;

  /// 場面の曲より先に探す音源（種族のテーマ・好きな曲など。[MusicCatalog.mainSongs]）
  List<String> _prefer = const [];
  final _suspend = <String>{};

  /// いまの割り込みは、全画面広告の間に始まったか
  bool _interruptedByAd = false;

  /// 読み込んでいる BGM のファイル（一時停止中も残る）
  String? _loaded;
  bool _paused = false;
  int _gen = 0;
  Future<void> _queue = Future.value();
  final _lastSe = <SoundEffect, DateTime>{};
  Timer? _duckEnd;

  /// 確認用（開発メニュー・テスト）
  BgmTrack? get scene => _scene;
  String? get loadedBgm => _loaded;
  bool get bgmPlaying => _loaded != null && !_paused;
  Set<String> get suspendReasons => Set.unmodifiable(_suspend);
  Map<String, String> get available => _available ?? const {};

  /// 入っている音源（名前 → ファイル）。まだなら読む。設定の画面で、選べる曲を出すため
  Future<Map<String, String>> loadAvailable() => _assets();

  static Future<Iterable<String>> _bundleAssets() async =>
      (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets();

  void attachLifecycle() => WidgetsBinding.instance.addObserver(this);
  void detachLifecycle() => WidgetsBinding.instance.removeObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        suspend('background');
      case AppLifecycleState.resumed:
        // 割り込みで止まっていた分も、アプリに戻ったら鳴らし直す
        if (_suspend.contains('background')) _suspend.remove('interrupted');
        resume('background');
      case AppLifecycleState.inactive:
        break;
    }
  }

  /// 着信・ほかのアプリの再生・イヤホンが外れた。終わりの知らせが来ないこともある
  /// （ほかのアプリの音楽が続いているなど）。そのときは、アプリに戻ったときか、
  /// BGM をオンにし直したときに再開する
  void _onInterruption({required bool began}) {
    if (!began) {
      resume('interrupted');
      return;
    }
    if (_suspend.contains('ad') && !_suspend.contains('interrupted')) {
      _interruptedByAd = true;
    }
    suspend('interrupted');
  }

  /// 設定を変える（保存は呼ぶ側）
  Future<void> apply(AudioSettings s) {
    final volumeOnly =
        s.bgmOn == _settings.bgmOn && s.bgmVolume != _settings.bgmVolume;
    if (s.bgmOn && !_settings.bgmOn) _suspend.remove('interrupted');
    _settings = s;
    if (!s.seOn) _run(_backend.stopSe);
    if (volumeOnly && bgmPlaying) {
      return _run(() => _backend.setBgmVolume(s.bgmVolume));
    }
    return _sync();
  }

  /// いまの場面の曲（null なら BGM なし）。[prefer] の音源があれば、前にある物から使う。
  /// 使う音源が変わらなければ、鳴らし直さない
  Future<void> setScene(BgmTrack? track, {List<String> prefer = const []}) {
    if (_scene == track && listEquals(_prefer, prefer)) return _queue;
    _scene = track;
    _prefer = List.unmodifiable(prefer);
    return _sync();
  }

  /// 鳴らさない理由を足す（'ad'・'background' など）
  Future<void> suspend(String reason) {
    if (!_suspend.add(reason)) return _queue;
    _run(_backend.stopSe);
    return _sync();
  }

  Future<void> resume(String reason) {
    if (!_suspend.remove(reason)) return _queue;
    if (reason == 'ad') {
      // 広告の動画の音で入った割り込みは、終わりの知らせが来ないことがある
      if (_interruptedByAd) _suspend.remove('interrupted');
      _interruptedByAd = false;
      // iOS：広告は音の扱いをアプリ全体で変える。次に鳴らす前に、そろえ直す
      _configured = false;
    }
    return _sync();
  }

  /// 効果音。オフ・止める理由がある・音源がない・連打 → 鳴らさない
  Future<void> play(SoundEffect se) async {
    if (!_settings.seOn || _suspend.isNotEmpty) return;
    final now = _now();
    final last = _lastSe[se];
    if (last != null && now.difference(last) < seThrottle) return;
    _lastSe[se] = now;
    final path = (await _assets())[se.file];
    if (path == null) return;
    await _ensureConfigured();
    await _run(() => _backend.playSe(path, _settings.seVolume));
  }

  /// 進化のジングル。BGM を少し下げて重ねる（BGM がオフでも、SE がオンなら鳴らす）。
  /// [hatch]：たまごからの孵化。孵化の音があればそれを使い、なければ進化と同じ
  Future<void> jingle({
    Duration length = const Duration(seconds: 4),
    bool hatch = false,
  }) async {
    if (_suspend.isNotEmpty) return;
    if (!_settings.seOn && !_settings.bgmOn) return;
    final assets = await _assets();
    final path =
        (hatch ? assets[SoundEffect.hatch.file] : null) ??
        assets[BgmTrack.evolve.file];
    if (path == null) return;
    await _ensureConfigured();
    final vol = _settings.bgmOn ? _settings.bgmVolume : _settings.seVolume;
    if (bgmPlaying) {
      await _run(() => _backend.setBgmVolume(_settings.bgmVolume * 0.3));
      _duckEnd?.cancel();
      _duckEnd = Timer(length, () {
        if (bgmPlaying) _run(() => _backend.setBgmVolume(_settings.bgmVolume));
      });
    }
    await _run(() => _backend.playSe(path, vol));
  }

  Future<void> dispose() async {
    _duckEnd?.cancel();
    _gen++;
    await _run(_backend.dispose);
  }

  // ---------------------------------------------------------------------------

  Future<Map<String, String>> _assets() async {
    if (_available != null) return _available!;
    try {
      _available = AudioCatalog.resolve(await _listAssets());
    } catch (e) {
      debugPrint('[Audio] 音源の一覧を読めない: $e');
      _available = const {};
    }
    return _available!;
  }

  Future<void> _ensureConfigured() async {
    if (_configured) return;
    _configured = true;
    await _run(() => _backend.configure(exclusive: false));
  }

  /// 失敗しても止めない。順番に 1 つずつ
  Future<void> _run(Future<void> Function() f) =>
      _queue = _queue.then((_) async {
        try {
          await f();
        } catch (e) {
          debugPrint('[Audio] 再生の失敗（鳴らさずに続ける）: $e');
        }
      });

  /// いま鳴っているべき曲にそろえる
  Future<void> _sync() async {
    final gen = ++_gen;
    String? target;
    var loop = true;
    if (_settings.bgmOn && _scene != null) {
      final assets = await _assets();
      if (gen != _gen) return;
      for (final name in _prefer) {
        target ??= assets[name];
      }
      if (target == null) {
        target = assets[_scene!.file];
        loop = _scene!.loop;
      }
    }
    final suspended = _suspend.isNotEmpty;
    if (target == null) {
      if (_loaded != null) {
        final was = _loaded;
        _loaded = null;
        _paused = false;
        await _fadeOut(gen, was);
        // 途中で別の曲が始まっていたら止めない
        if (_loaded == null) {
          await _run(() async {
            await _backend.stopBgm();
            await _backend.releaseFocus();
            // 効果音だけ：ほかのアプリの音楽と重ねてよい
            await _backend.configure(exclusive: false);
          });
        }
      }
      return;
    }
    if (suspended) {
      if (_loaded == null) return;
      final pause = !_paused;
      if (pause) _released = false;
      _paused = true;
      final release = !_released && _suspend.contains('background');
      if (release) _released = true;
      if (!pause && !release) return;
      // 止める・返すを続けて行う（間に再開が入ると、鳴っている曲を止めてしまう）
      await _run(() async {
        if (pause) await _backend.pauseBgm();
        if (release) await _backend.releaseFocus();
      });
      return;
    }
    if (_loaded == target) {
      if (_paused) {
        _paused = false;
        _configured = true;
        await _run(() async {
          // 広告が音の扱いを変えていることがあるので、毎回そろえる
          await _backend.configure(exclusive: true);
          await _backend.setBgmVolume(0);
          await _backend.resumeBgm();
        });
        await _fadeIn(gen);
      } else {
        // フェードの途中で同じ曲に戻った → 音量を戻す
        await _run(() => _backend.setBgmVolume(_settings.bgmVolume));
      }
      return;
    }
    if (_loaded != null && !_paused) await _fadeOut(gen, _loaded);
    if (gen != _gen) return;
    _loaded = target;
    _paused = false;
    _configured = true;
    final path = target;
    await _run(() async {
      await _backend.configure(exclusive: true);
      await _backend.playBgm(
        path,
        loop: loop,
        volume: fade == Duration.zero ? _settings.bgmVolume : 0,
      );
    });
    await _fadeIn(gen);
  }

  static const _fadeSteps = 8;

  Future<void> _fadeIn(int gen) async {
    if (fade == Duration.zero) {
      await _run(() => _backend.setBgmVolume(_settings.bgmVolume));
      return;
    }
    for (var i = 1; i <= _fadeSteps; i++) {
      if (gen != _gen) return;
      final v = _settings.bgmVolume * i / _fadeSteps;
      await _run(() => _backend.setBgmVolume(v));
      await Future<void>.delayed(fade ~/ _fadeSteps);
    }
  }

  Future<void> _fadeOut(int gen, String? what) async {
    if (fade == Duration.zero || what == null) return;
    for (var i = _fadeSteps - 1; i >= 0; i--) {
      if (gen != _gen) return;
      final v = _settings.bgmVolume * i / _fadeSteps;
      await _run(() => _backend.setBgmVolume(v));
      await Future<void>.delayed(fade ~/ _fadeSteps);
    }
  }
}
