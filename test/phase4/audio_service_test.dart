// Phase 4c：BGM・SE の再生基盤（報告書 85）。音を鳴らす部分は偽物に差し替えて、何をしたかを確かめる。
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/domain/audio/audio_catalog.dart';
import 'package:walk_pet/domain/audio/audio_service.dart';
import 'package:walk_pet/presentation/providers/ad_providers.dart';
import 'package:walk_pet/presentation/providers/audio_providers.dart';
import 'package:walk_pet/presentation/providers/providers.dart';

import '../helpers/test_harness.dart';

class FakeAudioBackend implements AudioBackend {
  final log = <String>[];
  String? bgm;
  bool bgmPaused = false;
  double volume = 0;
  bool fail = false;

  bool get bgmSounding => bgm != null && !bgmPaused && volume > 0;

  void _check() {
    if (fail) throw StateError('再生できない');
  }

  @override
  Future<void> configure({required bool exclusive}) async {
    this.exclusive = exclusive;
    log.add('configure');
  }

  /// ほかのアプリの音楽と重ねない設定か・音の優先権を持っているか
  bool? exclusive;
  bool focused = false;
  void Function({required bool began})? interruption;

  @override
  void listenInterruptions(void Function({required bool began}) onChange) =>
      interruption = onChange;
  @override
  Future<void> releaseFocus() async {
    log.add(bgmSounding ? '鳴っているのに release' : 'release');
    focused = false;
  }

  @override
  Future<void> playBgm(
    String path, {
    required bool loop,
    required double volume,
  }) async {
    _check();
    log.add('playBgm $path loop=$loop');
    bgm = path;
    bgmPaused = false;
    focused = true;
    this.volume = volume;
  }

  @override
  Future<void> setBgmVolume(double v) async => volume = v;
  @override
  Future<void> pauseBgm() async {
    log.add('pause');
    bgmPaused = true;
  }

  @override
  Future<void> resumeBgm() async {
    log.add('resume');
    bgmPaused = false;
    focused = true;
  }

  @override
  Future<void> stopBgm() async {
    log.add('stop');
    bgm = null;
  }

  @override
  Future<void> playSe(String path, double volume) async {
    _check();
    log.add('se $path');
  }

  @override
  Future<void> stopSe() async {}
  @override
  Future<void> dispose() async => log.add('dispose');
}

const _all = [
  'assets/audio/bgm_home.m4a',
  'assets/audio/bgm_island.wav',
  'assets/audio/bgm_evolve.m4a',
  'assets/audio/se_feed.m4a',
  'assets/images/pet/x.png',
];

void main() {
  late FakeAudioBackend backend;
  AudioService make({
    List<String> assets = _all,
    AudioSettings settings = const AudioSettings(bgmOn: true, seOn: true),
    DateTime Function()? now,
  }) => AudioService(
    backend: backend,
    settings: settings,
    listAssets: () async => assets,
    fade: Duration.zero,
    now: now,
  );

  setUp(() => backend = FakeAudioBackend());

  test('音源の名前は m4a → wav → mp3 の順に探す。ほかのファイルは使わない', () {
    final m = AudioCatalog.resolve([
      'assets/audio/bgm_home.wav',
      'assets/audio/bgm_home.m4a',
      'assets/audio/se_tap.mp3',
      'assets/audio/other.m4a',
    ]);
    expect(m['bgm_home'], 'audio/bgm_home.m4a');
    expect(m['se_tap'], 'audio/se_tap.mp3');
    expect(m.length, 2);
  });

  test('オフ：場面を決めても、効果音を呼んでも何も鳴らさない（音源の一覧も読まない）', () async {
    var listed = false;
    final a = AudioService(
      backend: backend,
      settings: const AudioSettings(bgmOn: false),
      listAssets: () async {
        listed = true;
        return _all;
      },
      fade: Duration.zero,
    );
    await a.setScene(BgmTrack.home);
    await a.play(SoundEffect.feed);
    expect(backend.log, isEmpty);
    expect(listed, isFalse);
  });

  test('曲が変わるときだけ切り替え、ループする。同じ曲では鳴らし直さない', () async {
    final a = make();
    await a.setScene(BgmTrack.home);
    await a.setScene(BgmTrack.home);
    await a.setScene(BgmTrack.home, prefer: ['bgm_island']);
    expect(backend.log.where((l) => l.startsWith('playBgm')), [
      'playBgm audio/bgm_home.m4a loop=true',
      'playBgm audio/bgm_island.wav loop=true',
    ]);
    expect(backend.bgmSounding, isTrue);
  });

  test('選んだ曲の音源がなければ共通の曲。音源がまったくなくても落ちない', () async {
    final a = make();
    await a.setScene(BgmTrack.home, prefer: ['bgm_home_night']);
    expect(backend.bgm, 'audio/bgm_home.m4a');

    backend = FakeAudioBackend();
    final none = make(assets: const []);
    await none.setScene(BgmTrack.home, prefer: ['bgm_island']);
    await none.play(SoundEffect.feed);
    await none.jingle();
    expect(backend.log.where((l) => l != 'configure'), isEmpty);
  });

  test('全画面広告・バックグラウンドの間は止め、すべての理由がなくなったら再開する', () async {
    final a = make();
    await a.setScene(BgmTrack.home);
    await a.suspend('ad');
    expect(backend.bgmPaused, isTrue);
    await a.play(SoundEffect.feed);
    expect(
      backend.log.where((l) => l.startsWith('se')),
      isEmpty,
      reason: '広告中は SE も鳴らさない',
    );
    await a.suspend('background');
    await a.resume('ad');
    expect(backend.bgmPaused, isTrue, reason: 'まだバックグラウンド');
    await a.resume('background');
    expect(backend.bgmSounding, isTrue);
    expect(
      backend.log.where((l) => l.startsWith('playBgm')),
      hasLength(1),
      reason: '最初からではなく再開',
    );
  });

  test('アプリのライフサイクル：バックグラウンド・画面ロックで止め、戻ったら再開', () async {
    final a = make();
    await a.setScene(BgmTrack.home);
    a.didChangeAppLifecycleState(AppLifecycleState.paused);
    await pumpEventQueue();
    expect(backend.bgmPaused, isTrue);
    a.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(backend.bgmSounding, isTrue);
  });

  // ---- ほかのアプリの音楽と重ねない（報告書 150） ----

  test('BGM を鳴らすときだけ重ねない設定。効果音だけなら重ねる', () async {
    final a = make();
    await a.setScene(BgmTrack.home);
    expect((backend.exclusive, backend.focused), (true, true));
    await a.apply(a.settings.copyWith(bgmOn: false));
    await pumpEventQueue();
    expect((backend.exclusive, backend.focused), (false, false));
    await a.play(SoundEffect.feed);
    expect(backend.exclusive, isFalse);

    backend = FakeAudioBackend();
    final b = make(settings: const AudioSettings(bgmOn: false, seOn: true));
    await b.setScene(BgmTrack.home);
    await b.play(SoundEffect.feed);
    expect((backend.exclusive, backend.focused), (false, false));
  });

  test('裏に回ったら優先権を返す。広告の間は返さない。広告のあと、扱いをそろえ直す', () async {
    final a = make();
    await a.setScene(BgmTrack.home);
    await a.suspend('ad');
    expect(backend.bgmPaused, isTrue);
    expect(backend.focused, isTrue, reason: '広告の間に、ほかの音楽を始めさせない');
    backend.exclusive = false; // 広告が変えた
    await a.resume('ad');
    expect((backend.exclusive, backend.bgmSounding), (true, true));

    // 広告を見ている途中で、アプリを離れた
    await a.suspend('ad');
    await a.suspend('background');
    expect(backend.focused, isFalse);
    await a.resume('background');
    expect((backend.bgmPaused, backend.focused), (true, false));
    await a.resume('ad');
    expect((backend.bgmSounding, backend.focused), (true, true));
    expect(backend.log.where((l) => l == 'release'), hasLength(1));
    expect(backend.log, isNot(contains('鳴っているのに release')));
  });

  test('着信・ほかのアプリの再生：止まり、OS の合図かアプリに戻ったときに 1 回だけ再開する', () async {
    final a = make();
    await a.setScene(BgmTrack.home);
    backend.interruption!(began: true);
    await pumpEventQueue();
    expect(backend.bgmPaused, isTrue);
    await a.play(SoundEffect.feed);
    expect(backend.log.where((l) => l.startsWith('se')), isEmpty);
    backend.interruption!(began: false);
    await pumpEventQueue();
    expect(backend.bgmSounding, isTrue);

    // 終わりの合図が来ない（ほかのアプリの音楽が続いている）→ 戻ったとき
    backend.interruption!(began: true);
    a.didChangeAppLifecycleState(AppLifecycleState.inactive);
    a.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(backend.bgmPaused, isTrue, reason: '離れていないので、勝手に鳴らさない');
    a.didChangeAppLifecycleState(AppLifecycleState.paused);
    a.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(backend.bgmSounding, isTrue);

    // 割り込みの間にオフ → 終わっても鳴らない。オンにし直したら鳴る
    backend.interruption!(began: true);
    await a.apply(a.settings.copyWith(bgmOn: false));
    backend.interruption!(began: false);
    await pumpEventQueue();
    expect(backend.bgm, isNull);
    backend.interruption!(began: true);
    await a.apply(a.settings.copyWith(bgmOn: true));
    await pumpEventQueue();
    expect(backend.bgmSounding, isTrue);
    expect(backend.log.where((l) => l.startsWith('playBgm')), hasLength(2));
  });

  test('広告の間に割り込みが入り、終わりの合図が来なくても、広告を閉じたら 1 回だけ再開する', () async {
    final a = make();
    await a.setScene(BgmTrack.home);
    await a.suspend('ad');
    backend.interruption!(began: true);
    await pumpEventQueue();
    expect(backend.bgmPaused, isTrue, reason: '広告の間は鳴らさない');
    await a.resume('ad');
    expect(backend.bgmSounding, isTrue);
    expect(backend.log.where((l) => l == 'resume'), hasLength(1));

    // 広告の前からの割り込み（通話など）は、広告を閉じても続いている
    backend.interruption!(began: true);
    await a.suspend('ad');
    await a.resume('ad');
    expect(backend.bgmPaused, isTrue);
    backend.interruption!(began: false);
    await pumpEventQueue();
    expect(backend.bgmSounding, isTrue);

    // 広告の間に裏へ回ったまま閉じた → 戻るまで鳴らさない
    await a.suspend('ad');
    await a.suspend('background');
    backend.interruption!(began: true);
    await a.resume('ad');
    expect(backend.bgmPaused, isTrue);
    await a.resume('background');
  });

  test('BGM オフ：広告が音の扱いを変えても、次の効果音はほかの音楽と重ねる', () async {
    var t = DateTime(2026, 12, 20, 10);
    final a = make(
      settings: const AudioSettings(bgmOn: false, seOn: true),
      now: () => t,
    );
    await a.setScene(BgmTrack.home);
    await a.play(SoundEffect.feed);
    t = t.add(const Duration(seconds: 1));
    await a.suspend('ad');
    backend.exclusive = true; // 広告が変えた
    await a.resume('ad');
    await a.play(SoundEffect.feed);
    expect(backend.log.where((l) => l.startsWith('se')), hasLength(2));
    expect(backend.exclusive, isFalse);
    expect(backend.bgm, isNull);
  });

  test('裏へ・表へをすばやくくり返しても、最後の状態にそろう', () async {
    final a = make();
    await a.setScene(BgmTrack.home);
    for (var i = 0; i < 5; i++) {
      unawaited(a.suspend('background'));
      unawaited(a.resume('background'));
    }
    await pumpEventQueue();
    expect((backend.bgmSounding, backend.focused), (true, true));
    unawaited(a.resume('background'));
    unawaited(a.suspend('background'));
    await pumpEventQueue();
    expect((backend.bgmSounding, backend.focused), (false, false));
    expect(backend.log, isNot(contains('鳴っているのに release')));
  });

  test('BGM をオフにすると止まる・音量は鳴らし直さずに変わる', () async {
    final a = make();
    await a.setScene(BgmTrack.home);
    await a.apply(a.settings.copyWith(bgmVolume: 0.3));
    expect(backend.volume, 0.3);
    expect(backend.log.where((l) => l.startsWith('playBgm')), hasLength(1));
    await a.apply(a.settings.copyWith(bgmOn: false));
    expect(backend.bgm, isNull);
    await a.apply(a.settings.copyWith(bgmOn: true));
    expect(backend.bgm, 'audio/bgm_home.m4a');
  });

  test('効果音：同じ音の連打は 100ms 以内なら 1 回。BGM がオフでも SE だけ鳴らせる', () async {
    var t = DateTime(2026, 12, 11, 10);
    final a = make(
      settings: const AudioSettings(bgmOn: false, seOn: true),
      now: () => t,
    );
    await a.play(SoundEffect.feed);
    t = t.add(const Duration(milliseconds: 50));
    await a.play(SoundEffect.feed);
    t = t.add(const Duration(milliseconds: 200));
    await a.play(SoundEffect.feed);
    expect(backend.log.where((l) => l.startsWith('se')), hasLength(2));
    await a.setScene(BgmTrack.home);
    expect(backend.bgm, isNull);
  });

  test('再生に失敗しても例外を出さない（ゲームは止めない）', () async {
    backend.fail = true;
    final a = make();
    await a.setScene(BgmTrack.home);
    await a.play(SoundEffect.feed);
    await a.setScene(BgmTrack.home, prefer: ['bgm_island']);
  });

  // ---- Phase 4g の追加確認（報告書 89 §サウンド） ----

  test('ジングルの間は BGM を下げ、終わったら元の音量にもどす（途中で広告が来ても）', () async {
    final a = make();
    await a.setScene(BgmTrack.home);
    final full = a.settings.bgmVolume;
    expect(backend.volume, full);
    await a.jingle(length: const Duration(milliseconds: 40));
    expect(backend.volume, closeTo(full * 0.3, 1e-9));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await pumpEventQueue();
    expect(backend.volume, full, reason: 'ジングルが終わったら戻る');

    // ジングル中に広告 → 広告のあいだにジングルが終わる → 広告が終わったら元の音量
    await a.jingle(length: const Duration(milliseconds: 40));
    await a.suspend('ad');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await pumpEventQueue();
    expect(backend.bgmPaused, isTrue);
    await a.resume('ad');
    expect(backend.bgmSounding, isTrue);
    expect(backend.volume, full);

    // BGM がオフのときは、下げる・戻すをしない（ジングルだけ鳴る）
    await a.apply(a.settings.copyWith(bgmOn: false));
    backend.log.clear();
    await a.jingle(length: const Duration(milliseconds: 10));
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(backend.bgm, isNull);
    expect(backend.log.where((l) => l.startsWith('se')), hasLength(1));
  });

  test('孵化は孵化の音。なければ進化と同じ音。効果音がオフでも BGM がオンなら鳴る', () async {
    String? played() =>
        backend.log.where((l) => l.startsWith('se ')).lastOrNull;
    const bgmOnly = AudioSettings(bgmOn: true, seOn: false);
    final a = make(
      assets: [..._all, 'assets/audio/se_hatch.wav'],
      settings: bgmOnly,
    );
    await a.jingle(hatch: true);
    expect(played(), 'se audio/se_hatch.wav');
    await a.jingle();
    expect(played(), 'se audio/bgm_evolve.m4a');

    backend = FakeAudioBackend();
    await make(settings: bgmOnly).jingle(hatch: true);
    expect(played(), 'se audio/bgm_evolve.m4a');

    // どちらもオフなら鳴らない
    backend = FakeAudioBackend();
    await make(
      settings: const AudioSettings(bgmOn: false, seOn: false),
    ).jingle(hatch: true);
    expect(backend.log, isEmpty);
  });

  test('広告とバックグラウンドが重なっても、どの順で終わっても最後に 1 回だけ再開する', () async {
    final a = make();
    await a.setScene(BgmTrack.home);
    // バックグラウンド → 広告 → バックグラウンドが先に終わる → 広告が終わる
    await a.suspend('background');
    await a.suspend('ad');
    await a.jingle();
    expect(
      backend.log.where((l) => l.startsWith('se')),
      isEmpty,
      reason: '止めている間はジングルも鳴らさない',
    );
    await a.resume('background');
    expect(backend.bgmPaused, isTrue, reason: 'まだ広告');
    a.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await pumpEventQueue();
    expect(backend.bgmPaused, isTrue, reason: 'inactive では変えない');
    await a.resume('ad');
    expect(backend.bgmSounding, isTrue);
    // 同じ理由を 2 回止めても、1 回の再開でもどる
    await a.suspend('ad');
    await a.suspend('ad');
    await a.resume('ad');
    expect(backend.bgmSounding, isTrue);
    expect(backend.log.where((l) => l == 'resume'), hasLength(2));
    expect(backend.log.where((l) => l.startsWith('playBgm')), hasLength(1));
  });

  test('BGM をオフにした直後は、フェードの途中でも鳴りはじめない', () async {
    final a = AudioService(
      backend: backend,
      settings: const AudioSettings(bgmOn: true, seOn: true),
      listAssets: () async => _all,
      fade: const Duration(milliseconds: 80),
    );
    // 鳴らしはじめのフェードの途中でオフ
    unawaited(a.setScene(BgmTrack.home));
    await Future<void>.delayed(const Duration(milliseconds: 25));
    await a.apply(a.settings.copyWith(bgmOn: false));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await pumpEventQueue();
    expect(backend.bgm, isNull);
    expect(backend.bgmSounding, isFalse);
    expect(backend.log.where((l) => l.startsWith('playBgm')), hasLength(1));

    // オフのまま場面が変わる・広告から戻る → 鳴らない
    await a.setScene(BgmTrack.home, prefer: ['bgm_island']);
    await a.suspend('ad');
    await a.resume('ad');
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(backend.bgm, isNull);
    expect(backend.log.where((l) => l.startsWith('playBgm')), hasLength(1));

    // 広告から戻るフェードの途中でオフ
    await a.apply(a.settings.copyWith(bgmOn: true));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(backend.bgmSounding, isTrue);
    await a.suspend('ad');
    unawaited(a.resume('ad'));
    await Future<void>.delayed(const Duration(milliseconds: 25));
    await a.apply(a.settings.copyWith(bgmOn: false));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await pumpEventQueue();
    expect(backend.bgm, isNull);
    expect(backend.bgmSounding, isFalse);
  });

  testWidgets('設定は端末に保存され、次の起動でも同じ。最初は BGM だけオン', (tester) async {
    final prefs = await preparePrefs({});
    ProviderContainer make() => ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        audioBackendProvider.overrideWithValue(backend),
      ],
    );
    final c1 = make();
    expect(c1.read(audioSettingsProvider), AudioSettings.initial);
    expect(AudioSettings.initial.bgmOn, isTrue);
    expect(AudioSettings.initial.seOn, isFalse);
    await c1
        .read(audioSettingsProvider.notifier)
        .update(
          const AudioSettings(
            bgmOn: true,
            bgmVolume: 0.4,
            seOn: false,
            seVolume: 0.7,
          ),
        );
    c1.dispose();
    final c2 = make();
    expect(
      c2.read(audioSettingsProvider),
      const AudioSettings(
        bgmOn: true,
        bgmVolume: 0.4,
        seOn: false,
        seVolume: 0.7,
      ),
    );
    // 全画面広告の表示中は止める（広告の仕組みの合図とつながっている）
    final gate = c2.read(fullScreenAdGateProvider);
    final audio = c2.read(audioServiceProvider);
    expect(gate.tryAcquire(), isTrue);
    expect(audio.suspendReasons, contains('ad'));
    gate.release();
    expect(audio.suspendReasons, isEmpty);
    c2.dispose();
  });

  // ---- Phase 4o：BGM の初期 ON ----

  group('BGM の初期設定', () {
    Future<(ProviderContainer, AudioSettings)> start(
      Map<String, Object> saved,
    ) async {
      final prefs = await preparePrefs(saved);
      final c = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          audioBackendProvider.overrideWithValue(backend),
        ],
      );
      addTearDown(c.dispose);
      return (c, c.read(audioSettingsProvider));
    }

    test('保存がない人（新規・一度も触っていない更新の人）だけオン。音量は 60%、効果音はオフ', () async {
      final (_, s) = await start({});
      expect((s.bgmOn, s.bgmVolume, s.seOn), (true, 0.6, false));
    });

    test('保存したオフは、アップデートしてもオフのまま', () async {
      final (_, s) = await start({
        AudioSettings.keyBgmOn: false,
        AudioSettings.keyBgmVolume: 0.2,
      });
      expect((s.bgmOn, s.bgmVolume), (false, 0.2));
    });

    test('変えた項目だけを保存する。オフにしたら、次もオフ', () async {
      final (c, s) = await start({});
      final prefs = c.read(sharedPreferencesProvider);
      final set = c.read(audioSettingsProvider.notifier);
      await set.update(s.copyWith(seOn: true));
      expect(prefs.containsKey(AudioSettings.keyBgmOn), isFalse);
      expect(prefs.getBool(AudioSettings.keySeOn), isTrue);
      await set.update(c.read(audioSettingsProvider).copyWith(bgmOn: false));
      expect(loadAudioSettings(prefs).bgmOn, isFalse);
      // 開発メニューの「はじめての設定で聞く」は保存しない
      await set.previewInitial();
      expect(c.read(audioSettingsProvider).bgmOn, isTrue);
      expect(loadAudioSettings(prefs).bgmOn, isFalse);
    });
  });
}
