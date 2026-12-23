import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show FlexParentData, RenderFlex;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/clock.dart';
import '../../../core/config/ad_config.dart';
import '../../../core/config/build_flags.dart';
import '../../../data/models/food.dart';
import '../../../data/models/pet_emotion.dart';
import '../../../domain/help/help_topics.dart';
import '../../../domain/pets/appetite.dart';
import '../../../domain/pets/food_taste.dart';
import '../../../domain/pets/sleep.dart';
import '../help/help_widgets.dart';
import '../items/special_items_view.dart';
import 'achievements_view.dart';
import 'idle_behavior.dart';
import '../../../domain/pets/idle_talk.dart';
import '../../providers/ad_providers.dart';
import '../../../domain/audio/audio_catalog.dart';
import '../../providers/audio_providers.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/mood.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/pet_care.dart';
import '../../../domain/pets/satiety.dart';
import '../../../domain/pets/scene.dart';
import '../../../domain/pets/pet_lines.dart';
import '../../../domain/pets/species.dart';
import '../../../domain/services/reward_service.dart';
import '../../../data/models/health_permission_status.dart';
import '../../providers/growth_providers.dart';
import '../../providers/honor_provider.dart';
import '../../providers/providers.dart';
import '../../widgets/food_helpers.dart';
import '../../widgets/home/home_dialogs.dart';
import '../../widgets/pet2/day_background.dart';
import '../../widgets/pet2/home_scene.dart';
import '../../../domain/pets/home_life.dart';
import '../../widgets/pet2/home_sky.dart';
import '../../widgets/pet2/home_stage.dart';
import '../../widgets/pet2/lively_pet.dart';
import '../../widgets/home/grow_feedback.dart';
import '../../widgets/food_guide_dialog.dart';
import '../../../domain/pets/egg_care.dart';
import '../../../domain/pets/food_growth.dart';
import '../../../data/db/dev_sandbox.dart';
import '../../widgets/pet2/pet_sprite.dart';
import '../../widgets/pet2/pet_status.dart';
import 'bond_overlay.dart';
import 'branch_select_screen.dart';
import 'collection_reveal.dart';
import 'dev_menu_screen.dart';
import 'dream_dialog.dart';
import 'egg_select_screen.dart';
import 'evolution_overlay.dart';
import 'feed_flow.dart';
import 'next_goals_card.dart';
import 'pets_screen.dart';
import 'scene_director.dart';
import 'notice_gate.dart';
import '../../../domain/home/attention.dart';
import '../../../domain/home/home_events.dart';
import '../../providers/attention_provider.dart';
import '../../widgets/attention_glow.dart';
import '../../widgets/home/pet_switcher.dart';
import '../../providers/hint_provider.dart';
import '../../../domain/services/emotion_service.dart';
import '../../widgets/big_text.dart';

/// 新しいホーム（Phase 2a）：ペットが主役。スクロールせずに 1 画面で見られるようにする。
class HomeTab extends ConsumerStatefulWidget {
  const HomeTab({
    super.key,
    required this.onWatchRewarded,
    required this.onShowSouvenirs,
    required this.onRequestPermission,
    required this.hasSouvenirs,
    this.active = true,
  });

  /// ホームのタブを表示している（ほかのタブの間は進化の演出を出さない）
  final bool active;

  final Future<void> Function() onWatchRewarded;
  final Future<void> Function() onShowSouvenirs;
  final Future<void> Function() onRequestPermission;
  final bool hasSouvenirs;

  @override
  ConsumerState<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends ConsumerState<HomeTab>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final _pet = LivelyPetController();

  /// 歩きまわる舞台・空（Phase 6-6）
  final _stage = HomeStageController();
  final _sky = HomeSkyController();

  /// なでる・ごはんなどの直後：自分からは歩かない・しぐさもしない
  Timer? _quiet;
  bool _foreground = true;

  /// 背景の絵の地面を、ペットの足もとに合わせるため（Phase 5-4）
  final _sceneKey = GlobalKey();
  final _petKey = GlobalKey();
  double _petSize = 0;
  double? _feetY;

  bool _measuring = false;

  /// 配置が終わったら足もとを測る。build だけでなく、画面の高さだけが変わったとき
  /// （バナー・画面分割など。配置だけがやり直される）にも呼ぶ
  void _scheduleMeasure() {
    if (_measuring) return;
    _measuring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measuring = false;
      if (mounted) _measureFeet();
    });
  }

  /// ペットの足もとの高さ（背景の上から）を測る。変わったときだけ描き直す
  void _measureFeet() {
    final scene = _sceneKey.currentContext?.findRenderObject() as RenderBox?;
    final pet = _petKey.currentContext?.findRenderObject() as RenderBox?;
    if (scene == null || pet == null || !scene.hasSize || !pet.hasSize) return;
    final bottom = pet.localToGlobal(
      Offset(0, pet.size.height),
      ancestor: scene,
    );
    // 画像の足もとは、下から 12%（AssetRules.foot）
    final feet = bottom.dy - _petSize * 0.12;
    if (_feetY == null || (feet - _feetY!).abs() > 1) {
      setState(() => _feetY = feet);
    }
  }

  /// 表情・動き・セリフを 1 つにまとめて出す係（Phase 6-7）
  late final SceneDirector _scene = SceneDirector(
    onClear: _pet.settle,
    // 終わったら、いまの状態を数えなおす（前の状態の顔・ことばに戻らない）
    onEnd: () {
      if (mounted) refreshPetStatus(ref);
    },
  );

  /// 食べている間になでられた分の反応（食べて、感想を言ったあとに出す）
  VoidCallback? _afterMeal;

  /// 演出を、つづき（食後の反応）もふくめて、すぐにやめる
  void _stopScene() {
    _afterMeal = null;
    _scene.stop();
  }

  /// 眠る・起きる・機嫌がなおる：見えている間だけ、ときどき数えなおす
  late final IdleScheduler _status = IdleScheduler(
    canRun: _stageClear,
    onBeat: () => refreshPetStatus(ref),
    gap: () => SceneRules.checkEvery,
  );

  /// 最後に話した状態・いまの機嫌
  String? _stateKey;
  PetMood? _mood;
  Object? _linePetId;

  /// 大事なお知らせ（目標の達成・どうぐの効果の終わり）を出している間
  bool _noticing = false;

  /// たまごをあたためている途中（連打で、二重にはじめない）
  bool _warming = false;

  /// ごはん・たまごのお世話で育った量と、その子（Ver.2.1）。[_grewTick] を進めるたびに、浮く数字・ゲージの光りを 1 回
  int _grew = 0;
  int _grewTick = 0;
  String? _grewPet;

  /// 出している間に、ほかの画面・広告・演出に隠れてしまったお知らせ（見えるようになったら、もう一度）
  SnackBar? _hidden;
  bool _evolving = false;

  /// 「最高の相棒」の演出中（Phase 6-3c）
  bool _bonding = false;
  late final _adShowing = ref.read(fullScreenAdGateProvider).showing;

  /// 再生済みの大よろこび（[petJoyProvider]）。作った時点のものは再生しない
  int _joySeen = 0;

  /// 終わったことを知らせたどうぐの効果
  final _endNoticed = <int>{};
  final _achNoticed = <String>{};

  // ---- 自発的なふるまい（Phase 4g） ----
  final _rand = math.Random();
  late final IdleScheduler _idle = IdleScheduler(
    canRun: _canIdle,
    onBeat: _idleBeat,
    gap: () => ref.read(idleFastProvider)
        ? IdleRules.nextGap(
            _rand,
            min: const Duration(seconds: 5),
            max: const Duration(seconds: 10),
          )
        : IdleRules.nextGap(_rand),
    // 開発メニューから頼まれたときは、ホームに戻ったらすぐ
    retry: () => _devPending ? const Duration(seconds: 1) : IdleRules.retry,
  );
  late final HomePresence _presence = HomePresence(
    ref.read(sharedPreferencesProvider),
    dev: DevSandbox.active.value,
  );
  final _recentLines = <String>[];
  IdleTopic? _lastTopic;

  /// 最後に操作した時刻（しばらく操作がないと眠くなる。保存しない）
  DateTime _lastActed = AppClock.now();

  /// 操作・ひとことの直後は自発的にふるまわない（タイマーで数える）
  Timer? _hold;
  Duration? _away;
  bool _greetPending = false;
  bool _devPending = false;
  IdleTopic? _devTopic;

  @override
  void initState() {
    super.initState();
    _scene.addListener(_onScene);
    _joySeen = ref.read(petJoyProvider)?.seq ?? 0;
    WidgetsBinding.instance.addObserver(this);
    // 広告が終わったら、待たせていた演出を出す
    _adShowing.addListener(_onAdChanged);
    // 上のお知らせカードが閉じたら、帯の強調を始めてよいか確かめなおす
    findNoticeShowing.addListener(_onNoticeChanged);
    _arrive();
    _syncIdle();
  }

  void _onScene() {
    if (mounted) setState(() {});
  }

  void _onNoticeChanged() {
    if (mounted) setState(() {});
  }

  void _onAdChanged() {
    if (_adShowing.value) _stopScene();
    // 出ている間は、舞台の動き・タイマーも止める
    if (!mounted) return;
    _syncIdle();
    setState(() {});
  }

  @override
  void didUpdateWidget(HomeTab old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _syncIdle();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _lastActed = AppClock.now();
      _arrive();
      refreshPetStatus(ref);
    } else if (state == AppLifecycleState.paused) {
      _presence.leave(AppClock.now());
    }
    _syncIdle();
  }

  @override
  void dispose() {
    _idle.stop();
    _status.stop();
    _scene
      ..removeListener(_onScene)
      ..dispose();
    _hold?.cancel();
    _quiet?.cancel();
    _evolutionRest?.cancel();
    _slide.dispose();
    findNoticeShowing.removeListener(_onNoticeChanged);
    _adShowing.removeListener(_onAdChanged);
    WidgetsBinding.instance.removeObserver(this);
    _presence.leave(AppClock.now());
    super.dispose();
  }

  /// ホームが見えているか（ほかのタブ・上に重なった全画面・全画面広告のときは false）
  bool get _visible => widget.active && _uncovered && !_adShowing.value;
  bool _uncovered = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 全画面の画面が上に重なると、Navigator が下の画面の動きを止める
    final uncovered = TickerMode.valuesOf(context).enabled;
    if (uncovered == _uncovered) return;
    _uncovered = uncovered;
    _syncIdle();
  }

  /// ホームが見えていて、アプリが前面のときだけタイマーを動かす
  void _syncIdle() {
    final life = WidgetsBinding.instance.lifecycleState;
    final foreground = life == null || life == AppLifecycleState.resumed;
    if (_foreground != foreground) {
      _foreground = foreground;
      if (mounted) setState(() {});
    }
    if (_visible && foreground) {
      _idle.start();
      _status.start();
      // 止めていたあいだに頼まれていた分（開発メニュー・おでむかえ）は、すぐ
      if (_devPending) {
        _idle.soon(const Duration(seconds: 1));
      } else if (_greetPending) {
        _idle.soon(const Duration(seconds: 3));
      }
    } else {
      _idle.stop();
      _status.stop();
      // 見えていない間に、ひとことを残さない（配置の途中かもしれないので、つぎの処理で）
      scheduleMicrotask(() {
        if (mounted && !(_visible && _foreground)) _stopScene();
      });
    }
  }

  /// アプリを開いた・戻ってきた：久しぶりならおでむかえ
  void _arrive() {
    _away = _presence.arrive(AppClock.now());
    if (IdleRules.shouldGreet(_away)) {
      _greetPending = true;
      _idle.soon(const Duration(seconds: 3));
    }
  }

  /// なでる・ごはんなど：操作への反応を優先し、自発的なふるまいは間隔を数えなおす
  void _userActed({bool halt = true}) {
    _lastActed = AppClock.now();
    _quiet?.cancel();
    _quiet = Timer(HomeLife.quietAfterUser, () {});
    if (halt) _stage.halt();
    _holdIdle(IdleRules.quietAfterUser);
    // おでむかえ・開発メニューの分は、操作が落ちついたら
    if (_greetPending || _devPending) {
      _idle.soon(IdleRules.quietAfterUser);
    } else {
      _idle.restart();
    }
  }

  /// いま自発的にふるまってよいか
  bool _canIdle() {
    if (!_stageClear()) return false;
    if (_scene.still) return false;
    if (_devPending) return true;
    // 仲間が来ている間は、仲間とのやりとりを先に
    if (_stage.guestId != null) return false;
    // 操作の直後・直前のひとこと（なでた反応など）を上書きしない
    return !(_hold?.isActive ?? false);
  }

  /// 歩く・しぐさをするなど、セリフのない動きを始めてよいか（ひとことの間は動いてよい）
  bool _canAct() =>
      !(_quiet?.isActive ?? false) && !_scene.still && _stageClear();

  /// ほかの画面・演出・広告が、ホームに重なっていない
  bool _stageClear() {
    if (!mounted || !widget.active) return false;
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return false;
    // ダイアログ・ボトムシート・ほかの画面が上にある
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    if (_evolving || _bonding) return false;
    if (NoticeGate.evolutionWaiting(ref.read(petsProvider))) return false;
    return !ref.read(fullScreenAdGateProvider).showing.value;
  }

  void _idleBeat() {
    final g = ref.read(homePetProvider);
    final phase =
        ref.read(dayPhaseOverrideProvider) ?? DayPhaseX.of(AppClock.now());
    // 時間がたった分の満腹度・機嫌を、このタイミングで数えなおす（専用のタイマーは作らない）
    refreshPetStatus(ref);
    final status = ref.read(petStatusProvider(g.id));
    final mood = status.mood;
    final sleeping = mood == PetMood.asleep;
    final c = idleContextFrom(
      pet: g,
      pets: ref.read(petsProvider),
      finds: ref.read(islandFindsProvider),
      island: ref.read(islandProvider),
      islandItems: ref.read(islandItemsProvider),
      phase: phase,
      sleeping: sleeping,
      hungry: mood == PetMood.hungry,
      mood: mood,
      // 眠そうな時間・しばらく操作していない → あくび・おひるねがふえる
      drowsy:
          status.rest == PetRest.sleepy ||
          AppClock.now().difference(_lastActed) >= IdleRules.drowsyAfter,
      away: _away,
      personality: BuildFlags.devTools && DevSandbox.active.value
          ? ref.read(devPersonalityProvider)
          : null,
    );
    final force = _devPending
        ? _devTopic
        : _greetPending
        ? IdleTopic.greet
        : null;
    final beat = IdleTalk.pick(
      c,
      _rand,
      recent: _recentLines,
      lastTopic: _lastTopic,
      force: force,
    );
    _devPending = false;
    _devTopic = null;
    _greetPending = false;
    _lastTopic = beat.topic;
    _remember(beat.line);
    // 眠る・あくび・大きなジャンプのときは、歩くのをやめて
    final still = !const {
      IdleMotion.none,
      IdleMotion.hearts,
      IdleMotion.notes,
    }.contains(beat.motion);
    _perform(
      PetScene(
        SceneRank.idle,
        line: beat.line,
        still: still,
        atLeast: switch (beat.motion) {
          IdleMotion.nap => const Duration(seconds: 6),
          IdleMotion.cheer => const Duration(milliseconds: 2200),
          IdleMotion.yawn => const Duration(milliseconds: 1600),
          _ => const Duration(milliseconds: 600),
        },
      ),
      (d) {
        // 座ってくつろいでいたら、あくび・おひるねは座ったまま
        final calm =
            beat.motion == IdleMotion.yawn || beat.motion == IdleMotion.nap;
        if (still && !(calm && _stage.stayDown(d))) _stage.halt();
        _pet.idle(beat.motion, hold: d);
      },
    );
    if (DevTools.enabled) {
      ref.read(idleLastBeatProvider.notifier).state = beat;
    }
  }

  /// 言ったことばを覚える（同じことばを、短い間にくり返さない。だまっていた回は空で数える）
  void _remember(String line) {
    _recentLines.add(line);
    if (_recentLines.length > IdleRules.memory) _recentLines.removeAt(0);
  }

  /// 眠そうか（しぐさ・行動が、ゆっくりになる）
  bool _drowsy() =>
      ref.read(petStatusProvider(ref.read(homePetProvider).id)).rest ==
          PetRest.sleepy ||
      AppClock.now().difference(_lastActed) >= IdleRules.drowsyAfter;

  /// 雲・流れ星の層。空の範囲は、背景の絵の空に合わせる（森の背景には出さない）
  Widget _skyLayer(PetGrowth g, DayPhase phase, bool alive) {
    if (!HomeWorld.of(g.speciesId).sky) return const SizedBox.shrink();
    final scene = ref.watch(homeScenesProvider).valueOrNull?[g.speciesId];
    return LayoutBuilder(
      builder: (context, box) {
        final feet = _feetY ?? box.maxHeight * 0.5;
        final h = scene == null
            ? 0.0
            : box.maxWidth * HomeBackground.zoom / scene.aspect;
        return HomeSky(
          controller: _sky,
          phase: phase,
          active: alive,
          top: scene == null ? box.maxHeight * 0.14 : feet - h * 0.74,
          bottom: scene == null ? box.maxHeight * 0.36 : feet - h * 0.55,
        );
      },
    );
  }

  DayPhase get _phase =>
      ref.watch(dayPhaseOverrideProvider) ?? DayPhaseX.of(AppClock.now());

  /// 演出を 1 つ始める。強い演出の途中なら始めない（false）
  bool _perform(
    PetScene scene,
    void Function(Duration length)? start, {
    VoidCallback? next,
  }) {
    if (!mounted) return false;
    final ok = _scene.play(
      scene,
      start: start,
      next: next,
      // 読み上げを使っているときは、セリフを長めに
      slow: MediaQuery.of(context).accessibleNavigation,
    );
    // ふとした表情は、ひとこと・反応にゆずる
    if (ok) _pet.dropWhim();
    if (ok && scene.line.isNotEmpty) _holdIdle(const Duration(seconds: 6));
    return ok;
  }

  /// 操作への反応：歩くのをやめて、その場で
  void _respond(
    String line,
    void Function(Duration hold) start, {
    Duration atLeast = const Duration(milliseconds: 2400),
  }) {
    _stage.halt();
    final ok = _perform(
      PetScene(SceneRank.user, line: line, atLeast: atLeast),
      start,
      next: () {
        refreshPetStatus(ref);
        final f = _afterMeal;
        _afterMeal = null;
        f?.call();
      },
    );
    // 食べている最中：食べて、感想を言ってから（最後の 1 回分だけ）
    if (!ok) {
      _afterMeal = () => _respond(line, start, atLeast: atLeast);
    }
  }

  /// いまの状態のひとこと（おなかすいた・ねむい・おみやげ など）。
  /// 状態が変わったときに 1 回だけ言って、数秒で消える
  void _tellState(
    PetGrowth g,
    PetMood mood, {
    required String key,
    required bool news,
  }) {
    if (!mounted || key == _stateKey || !_stageClear()) return;
    final quiet = PetLines.forMood(mood) == null && !news && _stateKey != null;
    if (quiet && _scene.now != null) {
      // ふつうの顔にもどっただけ：反応のあとに、わざわざ話さない
      _stateKey = key;
      return;
    }
    final drowsy = mood == PetMood.sleepy || mood == PetMood.waking;
    String say() => PetLines.forPet(
      g,
      mood: mood,
      branchPending: g.branchPending,
      hasSouvenir: widget.hasSouvenirs,
      random: _rand,
    );
    // さっき言ったことばは、できるだけ選ばない
    var line = say();
    for (var i = 0; i < 8 && _recentLines.contains(line); i++) {
      line = say();
    }
    final said = _perform(
      PetScene(SceneRank.state, line: line, still: drowsy && !news),
      (d) {
        if (news) return;
        if (drowsy) {
          _stage.halt();
          _pet.idle(IdleMotion.yawn, hold: d);
        } else if (SceneRules.symbol(mood) case final s?) {
          _pet.emote(s, const Color(0xFF6FA8DC));
        }
      },
    );
    if (said) {
      _stateKey = key;
      _remember(line);
    }
  }

  /// [d] のあいだ、自発的なふるまいを待たせる（長いほうを残す）
  void _holdIdle(Duration d) {
    final left = _holdUntil?.difference(DateTime.now());
    if (_hold?.isActive == true && left != null && left > d) return;
    _hold?.cancel();
    _hold = Timer(d, () {});
    _holdUntil = DateTime.now().add(d);
  }

  DateTime? _holdUntil;

  /// 進化の演出の、1 匹ごとの間（続けて全画面の演出が出つづけないように）
  static const _evolutionGap = Duration(milliseconds: 1500);
  Timer? _evolutionRest;

  /// 進化の演出（Ver.2.1：パートナーだけでなく、育てている子・島の子の全員）。
  /// パートナーが先、次は迎えた順。1 匹ずつ見せ、見おわった子だけ「見た」と保存する
  /// （途中で閉じても、残りの子は次の機会に出る）
  Future<void> _maybeShowEvolution() async {
    if (_evolving || !widget.active || _adShowing.value) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final queue = HomeEvents.evolutionQueue(ref.read(petsProvider));
    if (queue.isEmpty) return;
    final g = queue.first;
    _evolving = true;
    _stopScene();
    _stage.halt();
    var shown = false;
    try {
      final audio = ref.read(audioServiceProvider);
      await showEvolution(
        context,
        pet: g,
        from: g.stageSeen,
        onStep: (from) => audio.jingle(hatch: from == GrowthStage.egg),
      );
      await ref.read(gameActionsProvider).markEvolutionSeen(g.id);
      shown = true;
      // ホームで見ている子だけ、よろこぶ
      if (mounted && g.id == ref.read(homePetProvider).id) {
        _respond('', (d) => _pet.celebrate(hold: d));
      }
    } finally {
      if (shown && queue.length > 1 && mounted) {
        // 次の子の演出まで、少し間をあける（その間は、ほかのお知らせも待つ）
        _evolutionRest?.cancel();
        _evolutionRest = Timer(_evolutionGap, () {
          _evolving = false;
          if (mounted) setState(() {});
        });
      } else {
        _evolving = false;
        // 演出のあいだ待たせていたお知らせ（ちいさな目標）を出す
        if (mounted) setState(() {});
      }
    }
  }

  /// なかよし度が初めて最大になった演出（パートナーも島の仲間も。ペットごとに 1 回だけ）
  Future<void> _maybeShowBond() async {
    if (_bonding || _evolving || !widget.active || _adShowing.value) return;
    if (NoticeGate.evolutionWaiting(ref.read(petsProvider))) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final pet = ref
        .read(petsProvider)
        .where((p) => p.bondMaxPending)
        .firstOrNull;
    if (pet == null) return;
    _bonding = true;
    _stopScene();
    try {
      playSe(ref, SoundEffect.love);
      await showBondMax(context, pet);
      if (!mounted) return;
      await ref.read(gameActionsProvider).markBondMaxSeen([pet.id]);
      if (mounted && pet.id == ref.read(homePetProvider).id) {
        _respond('', (d) => _pet.cheer(hold: d));
      }
    } finally {
      _bonding = false;
      if (mounted) setState(() {});
    }
  }

  /// 思い出の品（Ver.2.1）：前からの達成分のまとめ・受け取ったのにまだ見ていないたからもの。
  /// 進化・最高の相棒の演出のあとに。広告・ほかのお知らせとは重ねない
  Future<void> _maybeShowCollection() async {
    if (_collecting || _bonding || _noticing || !_stageClear()) return;
    if (findNoticeShowing.value || NoticeGate.fullScreenBusy(ref)) return;
    if (ref.read(petsProvider).any((p) => p.bondMaxPending)) return;
    _collecting = true;
    _stopScene();
    try {
      await showWaitingCollection(context, ref);
    } finally {
      _collecting = false;
      if (mounted) setState(() {});
    }
  }

  bool _collecting = false;

  /// なでる（Phase 4e）：性格・なかよし度・続けてなでた回数で反応が変わる
  Future<void> _touch() async {
    _userActed();
    // 食べている間・反応の間は、うとうとや ひとりごとを先に終わらせる
    _scene.dropFrom(SceneRank.visit);
    playSe(ref, SoundEffect.pet);
    // なでる子は、触れた瞬間に決める（Ver.2.1。反応が返るまでに替わっても、同じ子）
    final id = ref.read(homePetProvider).id;
    // 画面で寝ていたら、起こす反応（Phase 4o。起こしただけで、なかよし度は変わらない）
    final asleep = ref.read(petStatusProvider(id)).mood == PetMood.asleep;
    final o = await ref.read(gameActionsProvider).pat(id, asleep);
    if (!mounted) return;
    if (o == null) {
      return _respond(PetLines.pick(PetLines.touched), (_) => _pet.hop());
    }
    _respond(o.line, (d) => _pet.react(o.reaction, hold: d));
    _showGrow(id, o.growth);
    if (o.sulked) {
      _snack(
        petById(ref.read(petsProvider), id)?.stage == GrowthStage.egg
            ? 'なですぎちゃったみたい……　なかよし度 −1（そだちは へりません）'
            : 'すねちゃった……　なかよし度 −1（時間をあけると、きげんがなおるよ）',
      );
    }
  }

  /// たまごをあたためる（Ver.2.1。[EggCare]）。かえったときは、今までの孵化の演出が出る
  Future<void> _warmEgg() async {
    if (_warming) return;
    _warming = true;
    try {
      _userActed();
      _scene.dropFrom(SceneRank.visit);
      // あたためる子は、押した瞬間に決める
      final id = ref.read(homePetProvider).id;
      final o = await ref.read(gameActionsProvider).warmEgg(id);
      if (!mounted || o.status == WarmStatus.unavailable) return;
      final warmed = o.status == WarmStatus.warmed;
      if (warmed) playSe(ref, SoundEffect.love);
      _respond(o.line, (_) {
        if (warmed) _pet.warmGlow();
      });
      _showGrow(id, o.growth);
    } finally {
      _warming = false;
    }
  }

  /// 「そだち +N」とゲージの光を 1 回（育っていなければ何もしない）
  void _showGrow(String petId, int amount) {
    if (amount <= 0) return;
    setState(() {
      _grew = amount;
      _grewPet = petId;
      _grewTick++;
    });
  }

  Future<void> _openFeed() async {
    _userActed();
    // あげる子は、ごはんを開いた瞬間に決め、選ぶ・確認・保存・反応まで同じ子を使う（Ver.2.1）
    final petId = ref.read(homePetProvider).id;
    final foodId = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      // 行が増えても切れないように（Ver.2.1）：中身の高さまで伸び、画面の 85% を超えたら中で送る
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      builder: (c) => _FeedSheet(petId: petId),
    );
    if (foodId == null || !mounted) return;
    final food = findFoodById(foodId);
    if (food == null) return;
    final r = await giveFood(context, ref, food, petId: petId);
    if (r == null || !mounted) return;
    // 選んでいた時間ではなく、あげたときから数える
    _userActed();
    if (r.status == FeedStatus.refused) {
      // おなかいっぱい：食材は減らない（満足・困り・怒りの顔）
      _respond(
        r.line,
        (d) => _pet.showExpression(r.expression, symbol: '💦', hold: d),
      );
      _snack('${Appetite.guide}（食材は へっていません）');
      return;
    }
    if (r.status != FeedStatus.fed) return _snack('いまは食べられません');
    // 好み（Phase 4）：だいすきは大よろこび。にがてでも食べる（なかよし度は必ず増える）
    playSe(
      ref,
      r.taste == FoodTaste.love ? SoundEffect.love : SoundEffect.feed,
    );
    // 食べる（だまって・その場で）→ 好みに合った顔と、感想
    void taste() => _respond(
      r.line,
      (d) => switch (r.taste) {
        FoodTaste.love => _pet.cheer(hold: d),
        // ちょっとにがて：困り顔（それでも ぜんぶ食べる）
        FoodTaste.meh => _pet.showExpression(
          PetExpression.troubled,
          symbol: '💦',
          hold: d,
        ),
        FoodTaste.normal => _pet.celebrate(hold: d),
      },
    );
    _afterMeal = null;
    if (!_pet.canEat) {
      taste();
    } else {
      final ok = _perform(
        const PetScene(SceneRank.eating, atLeast: LivelyPetController.eatFor),
        (d) => _pet.chew(d),
        next: taste,
      );
      // まだ前の分を食べている：その感想のあとに
      if (!ok) _afterMeal = taste;
    }
    if (r.gains.isNotEmpty) _snack(r.gains);
    if (food.kind != FoodKind.normal) _tellDream(petId);
    // ごはんで育った（Ver.2.1）：食べ終わるころに「そだち +N」とゲージの光りで知らせる。
    // 段階が進んだときは、今までの進化の演出が（食べ終わってから）出る
    if (r.growth > 0) {
      Future.delayed(LivelyPetController.eatFor, () {
        if (mounted) _showGrow(petId, r.growth);
      });
    }
  }

  /// 木の実で変身した（Ver.2.1）：はじめては「ゆめのちから」の案内を 1 枚。2 回目からは短い文だけ
  Future<void> _tellDream(String petId) async {
    // 食べおわって、姿が見えてから
    await Future<void>.delayed(LivelyPetController.eatFor);
    if (!mounted) return;
    final pet = petById(ref.read(petsProvider), petId);
    if (pet == null || pet.form == 'normal' || pet.dreamLeft <= 0) return;
    if (ref.read(hintsProvider).contains(HelpTopics.dream.id) ||
        !_stageClear()) {
      return _snack('🌙 ゆめのちから：あと ${pet.dreamLeft}回。たからものが 見つかるかも！');
    }
    await ref.read(hintsProvider.notifier).markSeen(HelpTopics.dream.id);
    if (mounted) await showDreamDialog(context, pet);
  }

  /// 舞台の上に「そだち +N」を重ねる（押せない。見ている子が育ったときだけ）
  Widget _growLayer(Widget stage) {
    final show = _grewTick > 0 && _grewPet == ref.read(homePetProvider).id;
    return Stack(
      fit: StackFit.expand,
      children: [
        stage,
        // ペットの右、からだの高さ（頭の上は ふきだし・ハートが出るので重ねない）
        // 札の大きさを測ってから置くので、文字が大きい・幅が狭いときも画面からはみ出さない
        if (show)
          Positioned.fill(
            child: CustomSingleChildLayout(
              delegate: GrowFloatLayout(
                // ペットの中心から右へ、およそ ペットの半分＋札の半分
                rightOfCenter: _petSize * 0.5 + 56,
                bottom: math.max(24.0, _petSize * 0.55),
              ),
              child: GrowFloat(key: ValueKey(_grewTick), amount: _grew),
            ),
          ),
      ],
    );
  }

  /// ふつうのお知らせ。大事なお知らせが出ている間は、消さずに、そのあとに出す
  void _snack(String text) {
    final m = ScaffoldMessenger.of(context);
    if (!_noticing) m.hideCurrentSnackBar();
    m.showSnackBar(
      SnackBar(duration: const Duration(seconds: 2), content: Text(text)),
    );
  }

  /// 大事なお知らせ：広告・ほかの画面・演出が終わってから、1 つずつ最後まで出す。
  /// 「知らせた」と記録する [seen] は、出すときに呼ぶ（待っている間に終わっても、次に開いたとき出る）
  void _notice(SnackBar bar, VoidCallback seen) {
    _noticing = true;
    ScaffoldMessenger.of(context).showSnackBar(bar).closed.whenComplete(() {
      _noticing = false;
      if (!mounted) return;
      if (_covered()) _hidden = bar;
      setState(() {}); // 待っているつぎのお知らせ
    });
    seen();
  }

  /// ホームの下の表示が、見えない状態か（ほかのタブでは見えるので、入れない）
  bool _covered() =>
      _adShowing.value ||
      _evolving ||
      _bonding ||
      !(ModalRoute.of(context)?.isCurrent ?? true);

  /// 呼びかけの帯（報告書 165 §2-3）。1 本だけ：
  /// ホームの子が成長先を選べる → ほかの子が選べる（迎えた順で最初の子へ） →
  /// 相棒ではないたまごが もうすぐかえる → たまごを迎えられる
  _Call? _callFor(PetGrowth g, List<PetGrowth> all, {required bool canAdopt}) {
    final ready = HomeEvents.branchReady(all);
    for (final e in ready) {
      if (e.petId == g.id) {
        return _Call(Icons.auto_awesome, '進化のときが来たよ！ どちらに育てる？', event: e);
      }
    }
    if (ready.isNotEmpty) {
      final names = [for (final e in ready) e.petName ?? ''];
      final who = switch (names.length) {
        1 => names[0],
        2 => '${names[0]}・${names[1]}',
        _ => '${names[0]} ほか${names.length - 1}匹',
      };
      return _Call(Icons.auto_awesome, '$whoが 進化を 待っているよ', event: ready.first);
    }
    // 相棒ではないたまごが、あと少し（見ている子なら、たまごのひとことで伝わる）
    for (final e in HomeEvents.hatchSoon(all)) {
      if (e.petId == g.id) continue;
      return _Call(
        Icons.egg_alt_outlined,
        '${e.petName}が もうすぐ うまれそう',
        event: e,
      );
    }
    if (g.grownUp && canAdopt) {
      // 光らせる・「！」を出すのは、ほかの用件と同じ決まり（最大 2 回・音なし。Ver.2.1 Step 4）
      return _Call(
        Icons.egg_alt_outlined,
        '新しいたまごをむかえられるよ',
        event: HomeEvents.eggReady(all),
      );
    }
    return null;
  }

  void _openCall(_Call call) {
    final e = call.event;
    if (e == null || e.kind == HomeEventKind.egg) {
      // 押して中を見た：もう光らせない（帯は、迎えるまで残る）
      if (e != null) ref.read(attentionProvider.notifier).confirm(e.key);
      Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const EggSelectScreen()));
      return;
    }
    // もうすぐかえるたまご：その子を見せるだけ（見たので、もう光らせない）
    if (e.kind == HomeEventKind.hatch) {
      final egg = petById(ref.read(switchablePetsProvider), e.petId!);
      if (egg == null) return;
      ref.read(attentionProvider.notifier).confirm(e.key);
      return _selectPet(egg);
    }
    // ほかの子が待っている（Ver.2.1 Step 3）：その子に切り替える（選ぶのは、その子の帯から）。
    // 島で自由に暮らす子は切り替えられないので、いままでどおり選択画面を開く
    if (e.petId != ref.read(homePetProvider).id) {
      final to = petById(ref.read(switchablePetsProvider), e.petId!);
      if (to != null) {
        _selectPet(to);
        return;
      }
    }
    // 押して中を見た：もう光らせない（帯は、選ぶまで残る）
    ref.read(attentionProvider.notifier).confirm(e.key);
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => BranchSelectScreen(petId: e.petId!)),
    );
  }

  // ---- ホームでの切り替え（Ver.2.1 Step 3。報告書 165 §2） ----

  /// 切り替えの横すべり（値は横のずれ。論理画素）。動きを減らす設定では使わない
  late final AnimationController _slide = AnimationController.unbounded(
    vsync: this,
  );
  bool _dragging = false;
  double _dragDx = 0;

  /// 2 匹目の説明を出している間
  bool _introShowing = false;

  /// 2 匹目の説明がまだ（出すまで、帯の強調を始めない）
  bool _introPending = false;

  bool get _still => MediaQuery.of(context).disableAnimations;

  /// いま切り替えてよいか：ごはん・保存の途中、進化などの演出中、ほかの画面が上にあるときは替えない
  bool _canSwitch() =>
      !_evolving &&
      !_bonding &&
      !_introShowing &&
      _scene.rank != SceneRank.eating &&
      !feedingNow(ref) &&
      !_warming &&
      _stageClear();

  /// [p] を見る。[dir]：+1 なら右から、-1 なら左から入ってくる（0 は並びで決める）。
  /// 見る子が替わるだけ：**おさんぽ相棒・歩数の行き先・BGM は変わらない**
  void _selectPet(PetGrowth p, {int dir = 0}) {
    final now = ref.read(homePetProvider);
    if (p.id == now.id || p.isFree || !_canSwitch()) return _settleSlide();
    if (dir == 0) {
      final list = ref.read(switchablePetsProvider);
      final from = list.indexWhere((x) => x.id == now.id);
      final to = list.indexWhere((x) => x.id == p.id);
      dir = to >= from ? 1 : -1;
    }
    _userActed();
    final partner = ref.read(growthProvider).id;
    ref.read(viewedPetIdProvider.notifier).state = p.id == partner
        ? null
        : p.id;
    if (_still) {
      _slide.value = 0;
      return;
    }
    final w = MediaQuery.sizeOf(context).width;
    _slide.value = dir * w * 0.35;
    _slide.animateTo(
      0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  /// となりの子へ。端まで来たら反対の端の子へ回る（Ver.2.1：最後の次は最初、最初の前は最後）。
  /// 1 匹なら替えない。2 匹なら左右どちらでも、もう 1 匹へ。
  /// 入ってくる向きはスワイプの向きのまま（回るときも、はらった方向から入る）
  void _step(int dir) {
    final list = ref.read(switchablePetsProvider);
    final i = list.indexWhere((x) => x.id == ref.read(homePetProvider).id);
    if (i < 0 || list.length < 2) return _settleSlide();
    _selectPet(list[(i + dir) % list.length], dir: dir);
  }

  void _settleSlide() {
    if (_slide.value == 0) return;
    if (_still) {
      _slide.value = 0;
      return;
    }
    _slide.animateTo(
      0,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
    );
  }

  /// スワイプ：画面の左右の端（約 24dp）は OS の「戻る」に残す。
  /// 横に 50dp 以上、または速くはらったら、となりの子へ。足りなければ元に戻る
  static const _edge = 24.0;
  static const _swipeMin = 50.0;
  static const _flick = 600.0;

  void _dragStart(DragStartDetails d) {
    final w = MediaQuery.sizeOf(context).width;
    final x = d.globalPosition.dx;
    _dragging = x > _edge && x < w - _edge && _canSwitch();
    _dragDx = 0;
    if (_dragging) _slide.stop();
  }

  void _dragUpdate(DragUpdateDetails d) {
    if (!_dragging) return;
    _dragDx += d.delta.dx;
    if (_still) return;
    final w = MediaQuery.sizeOf(context).width;
    // 指に少しだけ付いてくる（となりの子がいる気配）
    _slide.value = (_dragDx * 0.5).clamp(-w * 0.4, w * 0.4);
  }

  void _dragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    final v = d.primaryVelocity ?? 0;
    if (_dragDx <= -_swipeMin || v < -_flick) return _step(1);
    if (_dragDx >= _swipeMin || v > _flick) return _step(-1);
    _settleSlide();
  }

  void _dragCancel() {
    _dragging = false;
    _settleSlide();
  }

  /// 舞台（吹き出しとペット）を、スワイプできる場所にする。1 匹なら、いままでのまま
  Widget _swipeArea(Widget child, {required bool enabled}) {
    if (!enabled) return child;
    return GestureDetector(
      key: const Key('home-swipe'),
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _dragStart,
      onHorizontalDragUpdate: _dragUpdate,
      onHorizontalDragEnd: _dragEnd,
      onHorizontalDragCancel: _dragCancel,
      child: AnimatedBuilder(
        animation: _slide,
        child: child,
        builder: (context, child) {
          final dx = _slide.value;
          if (dx == 0) return child!;
          final w = MediaQuery.sizeOf(context).width;
          return Transform.translate(
            offset: Offset(dx, 0),
            child: Opacity(
              opacity: (1 - dx.abs() / (w * 0.6)).clamp(0.3, 1.0),
              child: child,
            ),
          );
        },
      ),
    );
  }

  /// 2 匹目を迎えた（または、すでに 2 匹以上いる人の更新後）：一度だけ説明する。
  /// 出す前に「見た」と保存する（途中で閉じても、もう一度は出さない）
  /// ホームの縦の並び（ペット以外の高さを測る）
  final _homeColumnKey = GlobalKey();

  /// ペットの場所を [_minStage] 残すのに要る高さ（Ver.2.1）。まだ測っていなければ null
  double? _needHeight;

  /// 狭い画面・大きい文字のとき、ペットの場所が細くなりすぎないように、ほかの欄の高さを
  /// 測って、ホーム全体を縦に伸ばす（そのぶんスクロールする）。ふつうの画面では何もしない。
  /// ほかの欄の高さは全体の高さで変わらないので、1 回測れば決まる
  /// 狭い画面・大きい文字で、まだ測っていない最初の 1 コマは、多めに取っておく
  /// （足りずに はみ出すのを防ぐ。測ったら、ちょうどの高さに直す）
  double _homeHeight(BuildContext context, double view) => math.max(
    math.max(view, _minHomeHeight),
    _needHeight ??
        (_stackedLayout(context)
            ? view +
                  math.max(800, MediaQuery.textScalerOf(context).scale(1) * 600)
            : 0),
  );

  void _fitHome(double view) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final flex = _homeColumnKey.currentContext?.findRenderObject();
      if (flex is! RenderFlex || !flex.hasSize) return;
      var fixed = 0.0;
      flex.visitChildren((c) {
        if (c is! RenderBox || !c.hasSize) return;
        final data = c.parentData;
        if (data is FlexParentData && (data.flex ?? 0) > 0) return; // ペットの場所
        fixed += c.size.height;
      });
      final need = fixed + _minStage(context);
      final old = _needHeight;
      if (old != null && (need - old).abs() <= 1) return;
      final before = _homeHeight(context, view);
      _needHeight = need;
      // 高さが変わるときだけ組み直す（ふつうの画面では何もしない）
      if ((_homeHeight(context, view) - before).abs() > 1) setState(() {});
    });
  }

  /// ペットの場所の最小の高さ。ふつうはペット 64 が見えて、なでられる大きさ（80）。
  /// 狭い画面・大きい文字（2 段の並び）では、縦にスクロールしてでもペットを小さくしすぎない（150）
  static double _minStage(BuildContext context) =>
      _stackedLayout(context) ? 150 : 80;

  Future<void> _showIntro() async {
    if (_introShowing) return;
    _introShowing = true;
    try {
      await ref.read(hintsProvider.notifier).markSeen(HelpTopics.partner.id);
      if (!mounted) return;
      // はじめは短く（4 点）。くわしい説明は ⓘ・なかま・ヘルプ
      await showHelpTopic(
        context,
        HelpTopics.partnerIntro,
        footer: HelpTopics.partnerIntroFooter,
      );
    } finally {
      _introShowing = false;
      if (mounted) setState(() {});
    }
  }

  /// 用が済んだ用件の強調の記録を片づける（ペットを読みこめているときだけ）
  void _pruneAttention(List<PetGrowth> all) {
    if (all.isEmpty || !ref.read(growthSupportedProvider)) return;
    final active = {for (final e in HomeEvents.all(all)) e.key};
    if (ref.read(attentionProvider).keys.every(active.contains)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(attentionProvider.notifier).prune(active);
    });
  }

  @override
  Widget build(BuildContext context) {
    // 開発メニュー：すぐにふるまう（ホームに戻ったら）
    ref.listen(idleDevRequestProvider, (_, next) {
      if (next == null) return;
      _devPending = true;
      _devTopic = next.topic;
      _idle.soon(const Duration(seconds: 1));
    });
    // 間隔を短くした・もどした：すぐに数えなおす
    ref.listen(idleFastProvider, (_, _) => _idle.restart());
    // おさんぽ相棒が替わった（「この子とおさんぽする」・新しいたまご）：その子を見る
    ref.listen(growthProvider.select((p) => p.id), (prev, next) {
      if (prev != null && prev != next) {
        ref.read(viewedPetIdProvider.notifier).state = null;
      }
    });
    // ホームで見ている子（Ver.2.1。歩数が入る子＝おさんぽ相棒は growthProvider）
    final g = ref.watch(homePetProvider);
    final switchable = ref.watch(switchablePetsProvider);
    final multi = switchable.length >= 2;
    // 食べたばかりの うれしい顔：おさんぽ相棒はいままでどおり。ほかの子は、その子の記録で決める
    final partnerEmotion = ref.watch(emotionProvider);
    final emotion = g.isPartner
        ? partnerEmotion
        : EmotionService.resolve(
            g.lastFedAt,
            satiety: g.satiety == null || g.stage == GrowthStage.egg
                ? null
                : Satiety.now(g, AppClock.now()),
          );
    final phase = _phase;
    final mood = ref.watch(petStatusProvider(g.id)).mood;
    final sleeping = mood == PetMood.asleep;
    final species = SpeciesCatalog.byId(g.speciesId);
    final override = ref.watch(expressionOverrideProvider);
    // ねむっているときは、ねむりの画像がなければ normal（おなかすいた顔で寝かせない）
    final expression =
        override ??
        // 食べたばかりは、うれしい顔（おなかぺこぺこ・すねているときは、そちら）。
        // なでた・食べたなどの一時的な表情は LivelyPet が持ち、これより優先する
        (emotion == PetEmotion.happy &&
                (mood == PetMood.good || mood == PetMood.normal)
            ? PetExpression.happy
            : mood.expression);
    // 大よろこび（食材・おみやげをもらった。ホームが前面のときに 1 回）
    final joy = ref.watch(petJoyProvider);
    // 広告・ダイアログ・進化の間と、食べている最中は待つ（見えない所で終わらせない）
    final clear = _stageClear();
    if (joy != null &&
        joy.seq != _joySeen &&
        clear &&
        _scene.rank != SceneRank.eating) {
      _joySeen = joy.seq;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _userActed();
        // ごほうびで目をさます（よろこんだあと、すぐ寝なおさない）
        if (sleeping) ref.read(gameActionsProvider).wakePet(g.id);
        playSe(ref, SoundEffect.reward);
        _respond(
          joy.line,
          (d) => _pet.cheer(hold: d),
          atLeast: const Duration(milliseconds: 3200),
        );
      });
    }
    // どうぐの効果が終わった（ホームが前面のときに 1 回知らせる）
    final ended = ref
        .watch(boostsProvider)
        .where((b) => b.ended && !_endNoticed.contains(b.id))
        .toList();
    // お祝いの演出が控えているときは、そのあとで
    final bondPending = ref.watch(
      petsProvider.select((l) => l.any((p) => p.bondMaxPending)),
    );
    // 進化の演出を待っている子（パートナー以外もふくむ。Ver.2.1）
    final evolutionWaiting = ref.watch(
      petsProvider.select(NoticeGate.evolutionWaiting),
    );
    // 思い出の品の演出・まとめのお知らせを待っている（Ver.2.1）
    final memories = ref.watch(collectionProvider.select(collectionWaiting));
    final calm =
        clear && !_noticing && !bondPending && !evolutionWaiting && !memories;
    // 2 匹目の説明（一度だけ）。ほかのお知らせ・演出・広告と重ねない。
    // 出すまでは、帯の強調も始めない（強調が説明の下に隠れて、1 回分むだにならないように）
    final introPending =
        multi && !ref.watch(hintsProvider).contains(HelpTopics.partner.id);
    _introPending = introPending;
    if (introPending &&
        calm &&
        !_introShowing &&
        !findNoticeShowing.value &&
        !NoticeGate.fullScreenBusy(ref)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _introShowing || !_stageClear() || _noticing) return;
        if (findNoticeShowing.value || NoticeGate.fullScreenBusy(ref)) return;
        _showIntro();
      });
    }
    if (_hidden case final bar? when calm) {
      _hidden = null;
      _noticing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _notice(bar, () {});
      });
    }
    if (ended.isNotEmpty && calm && !_noticing) {
      _noticing = true;
      _endNoticed.addAll(ended.map((b) => b.id));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final names = ended
            .map((b) {
              final i = b.item;
              return i == null ? b.itemId : '${i.emoji} ${i.name}';
            })
            .join('・');
        _notice(
          SnackBar(
            key: const Key('boost-ended'),
            content: Text('$namesの効果がおわったよ。ありがとう！'),
          ),
          () => ref.read(gameActionsProvider).markBoostEndsSeen(),
        );
      });
    }
    // ちいさな目標を達成した（ホームが前面のときに 1 回知らせる。Phase 4f）
    final freshDone = ref
        .watch(achievementsProvider)
        .where((r) => !r.seen && !_achNoticed.contains(r.id))
        .toList();
    // 進化の演出があるときは、演出を閉じてから出す（演出の下に隠れないように）
    if (freshDone.isNotEmpty && calm && !_noticing) {
      _noticing = true;
      _achNoticed.addAll(freshDone.map((r) => r.id));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        playSe(ref, SoundEffect.reward);
        _notice(
          SnackBar(
            key: const Key('achievement-done'),
            content: Text(
              achievementNotice(
                freshDone,
                // 一緒に届いたきねんひん（Ver.2.1）
                collection: ref.read(collectionProvider),
              ),
            ),
            duration: const Duration(seconds: 5),
          ),
          () => ref.read(gameActionsProvider).markAchievementsSeen(),
        );
      });
    }
    // 進化の演出（エネルギーで段階が進んでいたら、ホームが前面のときに 1 回）
    // 食べている最中は、食べおわってから
    final eating = _scene.rank == SceneRank.eating;
    if (evolutionWaiting && !_evolving && widget.active && !eating) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeShowEvolution();
      });
    }
    if (bondPending &&
        !evolutionWaiting &&
        !_bonding &&
        widget.active &&
        !eating) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeShowBond();
      });
    }
    if (memories &&
        clear &&
        !bondPending &&
        !_collecting &&
        !_noticing &&
        !findNoticeShowing.value &&
        !eating) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeShowCollection();
      });
    }
    // 状態のひとこと：状態が変わったら 1 回だけ（合わなくなった自発の演出は、すぐ終わらせる）
    final news = g.branchPending || widget.hasSouvenirs;
    final key =
        '${g.id}/${g.stage}/${PetLines.forMood(mood) == null ? '' : mood.name}/${g.branchPending}/${g.nearGrowth}/${widget.hasSouvenirs}';
    // ペットを切り替えた：前のペットのひとこと・話題の記憶は持ち越さない
    final switched = _linePetId != null && _linePetId != g.id;
    _linePetId = g.id;
    if (switched) {
      _recentLines.clear();
      _lastTopic = null;
      _afterMeal = null;
      _stateKey = null;
    }
    final turned =
        _mood != null &&
        _mood != mood &&
        (PetLines.forMood(mood) != null || PetLines.forMood(_mood!) != null);
    _mood = mood;
    if (switched || turned || key != _stateKey) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (switched) {
          _stopScene();
        } else if (turned) {
          _scene.dropFrom(sleeping ? SceneRank.visit : SceneRank.idle);
        }
        _tellState(g, mood, key: key, news: news);
      });
    }
    final dark = phase.isDark;
    // 見えているときだけ動かす（ほかのタブ・裏・全画面広告の間は止める）
    final alive = _visible && _foreground;
    final onBg = dark ? Colors.white : const Color(0xFF33402F);

    _scheduleMeasure();
    return Stack(
      key: _sceneKey,
      children: [
        Positioned.fill(
          child: HomeBackground(
            speciesId: g.speciesId,
            phase: phase,
            feetY: _feetY,
          ),
        ),
        Positioned.fill(child: _skyLayer(g, phase, alive)),
        SafeArea(
          bottom: false,
          child: LayoutBuilder(
            builder: (context, box) {
              _scheduleMeasure();
              final all = ref.watch(petsProvider);
              final canAdopt =
                  GrowthRules.canAdoptEgg(all.map((p) => p.stage)) &&
                  PetCare.hasRoom(PetCare.raising(all));
              // ペットの大きさは残った場所で決める（案内カード・バナー・大きい文字の分だけ小さく）。
              // ボタンがバナーの下に隠れてスクロールしないと押せない、を防ぐ
              final maxPet = math.min(
                box.maxWidth * 0.58,
                box.maxHeight * 0.36,
              );
              // 狭い・文字が大きいとき：名前の欄を 1 行にまとめて、ペットの場所を残す
              // （種族・称号はステータス・きろくで見られる。Phase 4m）
              final room =
                  box.maxHeight / MediaQuery.textScalerOf(context).scale(1);
              final compact = room < _compactHomeHeight;
              _fitHome(box.maxHeight);
              final call = _callFor(g, all, canAdopt: canAdopt);
              final calling = call != null;
              _pruneAttention(all);
              // たまごのお世話の、はじめての説明（1 回だけ。呼びかけの帯があるときは待つ）
              final egg = g.stage == GrowthStage.egg;
              final eggHint =
                  egg &&
                  !calling &&
                  !ref.watch(hintsProvider).contains(HelpTopics.egg.id);
              final goals = _goalsFor(room) - (calling || eggHint ? 1 : 0);
              return SingleChildScrollView(
                // ふつうは 1 画面に収まる。極端に狭いときだけスクロールする
                child: SizedBox(
                  // ペットの場所が足りなければ、そのぶん縦に伸ばしてスクロールする（Ver.2.1）
                  height: _homeHeight(context, box.maxHeight),
                  child: Column(
                    key: _homeColumnKey,
                    children: [
                      _TopBar(
                        onRequestPermission: widget.onRequestPermission,
                        dark: dark,
                      ),
                      if (DevSandbox.active.value &&
                          !ref.watch(hideDevMarksProvider))
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: PreparingBadge(label: '開発用データで動いています'),
                        ),
                      // 使用中のどうぐ（Phase 4d。使っていなければ何も出さない）
                      const _BoostChips(),
                      // ミニアイコン（Ver.2.1。育てている子が 2 匹以上のときだけ）
                      if (multi)
                        PetSwitcher(
                          viewedId: g.id,
                          waiting: {
                            for (final e in HomeEvents.branchReady(switchable))
                              e.petId!,
                          },
                          onSelect: _selectPet,
                          onInfo: () =>
                              showHelpTopic(context, HelpTopics.partner),
                          compact: compact,
                        ),
                      // 吹き出しとペット
                      // 大きさを決めきって渡し、描画の境い目も置く：中でペットが毎コマ動いても、
                      // 画面全体の配置・描き直しにしない
                      Expanded(
                        child: _growLayer(
                          _swipeArea(
                            enabled: multi,
                            SizedBox.expand(
                              child: RepaintBoundary(
                                child: LayoutBuilder(
                                  builder: (context, area) {
                                    _scheduleMeasure();
                                    // 狭いときは吹き出しを出さずにペットを優先
                                    final bubble = area.maxHeight >= 150;
                                    final line = _scene.line;
                                    // 吹き出しの場所は、いつも空けておく（出る・消えるで、ペットの
                                    // 大きさや高さを変えない）。余裕があれば 2 行分
                                    final text = MediaQuery.textScalerOf(
                                      context,
                                    ).scale(14);
                                    final reserve = math.max(
                                      text * 1.5 + 16,
                                      math.min(
                                        text * 3 + 16,
                                        area.maxHeight - maxPet * 1.25 - 4,
                                      ),
                                    );
                                    return Column(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        // 吹き出しは、歩いているペットに付いていく（端では止まる）
                                        if (bubble)
                                          SizedBox(
                                            height: reserve,
                                            width: double.infinity,
                                            child: line.isEmpty
                                                ? null
                                                : AnimatedBuilder(
                                                    animation: _stage.actor,
                                                    child: _SpeechBubble(
                                                      key: ObjectKey(
                                                        _scene.now,
                                                      ),
                                                      text: line,
                                                    ),
                                                    builder: (context, child) =>
                                                        OverflowBox(
                                                          // 長いセリフは、上へはみ出す。2 匹以上では
                                                          // 上にミニアイコンがあるので、はみ出さずに
                                                          // 空けた場所へ縮めて収める（Ver.2.1）
                                                          maxHeight: multi
                                                              ? reserve
                                                              : double.infinity,
                                                          alignment: Alignment(
                                                            _stage.actor.u
                                                                    .clamp(
                                                                      -1.0,
                                                                      1.0,
                                                                    ) *
                                                                0.85,
                                                            1,
                                                          ),
                                                          minWidth: 0,
                                                          child: multi
                                                              ? FittedBox(
                                                                  fit: BoxFit
                                                                      .scaleDown,
                                                                  alignment:
                                                                      Alignment
                                                                          .bottomCenter,
                                                                  child: child,
                                                                )
                                                              : child,
                                                        ),
                                                  ),
                                          ),
                                        if (bubble) const SizedBox(height: 4),
                                        Flexible(
                                          child: LayoutBuilder(
                                            builder: (context, c) {
                                              _petSize = math.max(
                                                0.0,
                                                math.min(maxPet, c.maxHeight),
                                              );
                                              return SizedBox(
                                                key: _petKey,
                                                width: c.maxWidth,
                                                height: math.min(
                                                  _petSize * 1.25,
                                                  c.maxHeight,
                                                ),
                                                child: HomeStage(
                                                  controller: _stage,
                                                  sky: _sky,
                                                  petControl: _pet,
                                                  pet: g,
                                                  phase: phase,
                                                  active: alive,
                                                  canAct: _canAct,
                                                  // ひとこと・反応の間は、ふとした表情をはさまない
                                                  quiet: () =>
                                                      _scene.now == null,
                                                  mood: mood,
                                                  busy: () =>
                                                      _scene.rank ==
                                                      SceneRank.eating,
                                                  drowsy: _drowsy,
                                                  expression: expression,
                                                  size: _petSize,
                                                  sleeping: sleeping,
                                                  onPat: _touch,
                                                  onCall: () =>
                                                      _userActed(halt: false),
                                                  onSay: (line) {
                                                    // ひとこと 1 回分として数える（回数はふやさない）
                                                    _perform(
                                                      PetScene(
                                                        SceneRank.visit,
                                                        line: line,
                                                      ),
                                                      null,
                                                    );
                                                    _idle.restart();
                                                  },
                                                ),
                                              );
                                            },
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      _NamePlate(
                        pet: g,
                        species: species,
                        color: onBg,
                        compact: compact,
                        onRename: () =>
                            showRenamePetDialog(context, ref, petId: g.id),
                        // 2 匹以上：おさんぽ相棒の印、またはこの子とおさんぽするボタン
                        walking: multi ? g.isPartner : null,
                        onWalk: () => walkWithFlow(context, ref, g),
                      ),
                      const SizedBox(height: 6),
                      _StatusCard(
                        pet: g,
                        grewTick: _grewPet == g.id ? _grewTick : 0,
                        achieved: ref.watch(achievementsProvider).length,
                        goals: ref.watch(shownAchievementsProvider).length,
                      ),
                      if (call != null)
                        _CallToAction(
                          icon: call.icon,
                          text: call.text,
                          event: call.event,
                          canStart:
                              calm && !findNoticeShowing.value && !introPending,
                          canContinue: clear,
                          check: () =>
                              _stageClear() &&
                              !_noticing &&
                              !_introPending &&
                              !_introShowing &&
                              !findNoticeShowing.value &&
                              !NoticeGate.fullScreenBusy(ref),
                          onTap: () => _openCall(call),
                        ),
                      if (eggHint)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                          child: FirstHint(topic: HelpTopics.egg),
                        ),
                      // つぎの お楽しみ（Phase 6-3e）。狭い画面ほど件数を減らし、
                      // ペットの場所を先に残す
                      if (goals > 0) NextGoalsCard(limit: goals),
                      _ActionRow(
                        onFeed: _openFeed,
                        // たまごのあいだは、ごはんの代わりに「あたためる」（Ver.2.1）
                        onWarm: egg ? _warmEgg : null,
                        warmed: g.warmedToday,
                        onSouvenir: widget.onShowSouvenirs,
                        hasSouvenirs: widget.hasSouvenirs,
                        onWatchRewarded: widget.onWatchRewarded,
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------

class _TopBar extends ConsumerWidget {
  const _TopBar({required this.onRequestPermission, required this.dark});
  final Future<void> Function() onRequestPermission;
  final bool dark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final permission = ref.watch(healthPermissionProvider);
    final stepAsync = ref.watch(stepProvider);
    final streak = ref.watch(streakProvider);
    final statuses = ref.watch(rewardStatusListProvider);
    final step = stepAsync.valueOrNull;
    final known = step != null && !step.loadFailed;
    // 次の目標（まだ届いていないおみやげのうち、いちばん近いもの）
    final locked = [
      for (final s in statuses)
        if (s.status == RewardStatusType.locked) s.food.requiredSteps,
    ]..sort();
    final goal = locked.isEmpty
        ? allFoods.map((f) => f.requiredSteps).reduce(math.max)
        : locked.first;

    Widget stepsBody;
    if (!permission.canReadSteps) {
      stepsBody = TextButton.icon(
        onPressed: onRequestPermission,
        icon: const Icon(Icons.directions_walk),
        // 大きい文字では「許／可」で切れないよう、ことばの区切りで折り返す（Ver.2.1）
        label: const Wrap(children: [Text('歩数を'), Text('使う許可')]),
      );
    } else {
      stepsBody = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                const Text('きょう ', style: TextStyle(fontSize: 12)),
                Text(
                  known ? fmtNumber(step.steps) : '？',
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Text(' 歩', style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: known ? (step.steps / goal).clamp(0.0, 1.0) : 0,
              minHeight: 6,
              backgroundColor: Colors.black12,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            !known
                ? (step == null ? '歩数を確認しています' : '歩数を取得できませんでした')
                : locked.isEmpty
                ? 'きょうのおみやげ ぜんぶ見つけた！'
                : 'つぎのおみやげまで ${fmtNumber(goal - step.steps)} 歩',
            style: const TextStyle(fontSize: 11),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          _TodayOnlyNote(
            // iPhone は、読み取りを断られていても 0 歩としか わからない
            zeroOnIos:
                known &&
                step.steps == 0 &&
                permission == HealthPermissionStatus.requested,
          ),
        ],
      );
    }
    // 狭い画面・大きい文字（Ver.2.1）：連続記録を歩数の下の段へ。横に並べると、どちらも
    // 縮んだり折り返したりして読みにくいため
    final stacked = _stackedLayout(context);
    final streakCard = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: stacked ? double.infinity : 110),
      child: InkWell(
        key: const Key('rest-ticket-help'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => showRestTicketHelp(context, tickets: streak.restTickets),
        child: _Glass(
          child: stacked
              // 2 段のとき：横 1 列に並べ、入りきらなければ折り返す（縦に高くしない）
              ? Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '🔥 ${streak.currentStreak}日',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text.rich(
                      TextSpan(
                        text: '🎫 おやすみ券 ${streak.restTickets} ',
                        children: [
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Icon(
                              Icons.info_outline,
                              size: 12,
                              color: Colors.grey.shade700,
                            ),
                          ),
                        ],
                      ),
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                )
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '🔥 ${streak.currentStreak}日',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '🎫 おやすみ券 ${streak.restTickets}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.info_outline,
                            size: 12,
                            color: Colors.grey.shade700,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
    final tools = Column(
      children: [
        IconButton(
          tooltip: '設定',
          color: dark ? Colors.white : null,
          icon: const Icon(Icons.settings),
          onPressed: () => showSettingsDialog(context, ref),
        ),
        if (DevTools.enabled && !ref.watch(hideDevMarksProvider))
          IconButton(
            tooltip: '開発メニュー',
            color: dark ? Colors.white : null,
            icon: const Icon(Icons.construction),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const DevMenuScreen())),
          ),
      ],
    );
    if (stacked) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: _Glass(child: stepsBody),
                  ),
                  const SizedBox(height: 6),
                  streakCard,
                ],
              ),
            ),
            tools,
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _Glass(child: stepsBody)),
          const SizedBox(width: 8),
          streakCard,
          tools,
        ],
      ),
    );
  }
}

/// 狭い画面・大きい文字のとき、横に並べていた物を縦に積む（Ver.2.1）。
/// ふつうの画面（幅 320 以上で文字 1.3 倍まで）では、いままでの並びのまま
bool _stackedLayout(BuildContext context) {
  final scale = MediaQuery.textScalerOf(context).scale(1);
  final width = MediaQuery.sizeOf(context).width;
  return scale >= 1.5 || width / scale < 240;
}

/// 歩数の下の 1 行（Phase 6-5）：今日の分は今日のうちに。タップでくわしい説明
class _TodayOnlyNote extends StatelessWidget {
  const _TodayOnlyNote({required this.zeroOnIos});
  final bool zeroOnIos;

  @override
  Widget build(BuildContext context) => InkWell(
    key: const Key('today-only-note'),
    onTap: () => showHelpTopic(
      context,
      zeroOnIos ? HelpTopics.stepsTrouble(isIOS: true) : HelpTopics.steps,
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            zeroOnIos ? '歩いても 0歩のままのときは' : 'きょうの分は、今日のうちに会いにきてね',
            style: TextStyle(fontSize: 10, color: Colors.grey.shade800),
          ),
          const SizedBox(width: 2),
          Icon(Icons.info_outline, size: 12, color: Colors.grey.shade700),
        ],
      ),
    ),
  );
}

/// これより低い画面（極端に狭い・文字がとても大きい）では、縦にスクロールして全部を見せる
const _minHomeHeight = 420.0;

/// これより狭い（文字の大きさで割った高さ）ときは、名前の欄を 1 行にまとめる
const _compactHomeHeight = 440.0;

/// 「つぎの お楽しみ」の件数（文字の大きさで割った高さで決める）。
/// iPhone SE くらいの画面は 1 件、それより狭ければ出さない（ペットが小さくなりすぎるため）
int _goalsFor(double room) => room < 480 ? 0 : (room < 620 ? 1 : 2);

String fmtNumber(int n) {
  final s = n.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

class _Glass extends StatelessWidget {
  const _Glass({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.85),
      borderRadius: BorderRadius.circular(16),
    ),
    child: DefaultTextStyle.merge(
      style: const TextStyle(color: Color(0xFF33402F)),
      child: child,
    ),
  );
}

class _SpeechBubble extends StatelessWidget {
  const _SpeechBubble({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 280),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
    ),
    child: AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: Text(
        text,
        key: ValueKey(text),
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 14, color: Color(0xFF33402F)),
      ),
    ),
  );
}

class _NamePlate extends StatelessWidget {
  const _NamePlate({
    required this.pet,
    required this.species,
    required this.color,
    required this.onRename,
    this.compact = false,
    this.walking,
    this.onWalk,
  });
  final PetGrowth pet;
  final SpeciesDef species;
  final Color color;
  final VoidCallback onRename;
  final bool compact;

  /// 育てている子が 2 匹以上のとき：おさんぽ相棒なら true、ほかの子なら false（1 匹なら null）
  final bool? walking;
  final VoidCallback? onWalk;

  static const _walkingStyle = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w700,
  );

  /// 「いっしょにおさんぽ中」／「この子とおさんぽする」（狭い画面でも出す。Ver.2.1）
  Widget? _walk() => switch (walking) {
    null => null,
    // 大きい文字では「いっしょに／おさんぽ中」で折り返す（「中」だけ残さない）
    true => const Wrap(
      key: Key('home-walking'),
      alignment: WrapAlignment.center,
      children: [
        Text('👣 いっしょに', style: _walkingStyle),
        Text('おさんぽ中', style: _walkingStyle),
      ],
    ),
    false => Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: FilledButton.tonal(
        key: const Key('home-walk-with'),
        onPressed: onWalk,
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          visualDensity: VisualDensity.compact,
        ),
        child: const Text('👣 この子とおさんぽする', textAlign: TextAlign.center),
      ),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final form = pet.form != 'normal'
        ? DreamForm.all.firstWhere((f) => f.id == pet.form).name
        : species.formName(pet.stage, pet.branch);
    // 狭い・文字が大きいときは、名前を 2 行まで折り返す（「ぴよ…」と切らない。Ver.2.1）
    final name = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            pet.name,
            maxLines: linesFor(context, compact ? 2 : 1),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 16 : 18,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Icon(Icons.edit, size: 14, color: Colors.grey.shade500),
      ],
    );
    if (compact && pet.satiety != null) {
      return GestureDetector(
        onTap: onRename,
        child: Container(
          key: const Key('name-plate-compact'),
          margin: const EdgeInsets.symmetric(horizontal: 12),
          padding: const EdgeInsets.only(left: 14, right: 4),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(20),
          ),
          // 名前・機嫌と満腹度を 1 列に詰めると、名前が切れていた。折り返して並べる（Ver.2.1）
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              name,
              HomePetStatusRow(pet: pet, compact: true),
              ?_walk(),
            ],
          ),
        ),
      );
    }
    return GestureDetector(
      onTap: onRename,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // えらんだ称号（Phase 4j。えらんでいなければ出さない）
            Consumer(
              builder: (context, ref, _) {
                final honor = ref.watch(honorProvider)?.honor;
                if (honor == null) return const SizedBox.shrink();
                return Text(
                  '〈$honor〉',
                  key: const Key('home-honor'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFB07A00),
                  ),
                );
              },
            ),
            name,
            Text(
              '${species.name}・$form${pet.stars == 0
                  ? ''
                  : pet.stars <= 5
                  ? '  ${'★' * pet.stars}'
                  : '  ★×${pet.stars}'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
            // 機嫌・満腹度・ステータス（Phase 4m。旧データで動くときは出さない）
            if (pet.satiety != null) HomePetStatusRow(pet: pet),
            ?_walk(),
          ],
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.pet,
    required this.achieved,
    required this.goals,
    this.grewTick = 0,
  });
  final PetGrowth pet;

  /// ごはんで育った回（0 ならなし）。替わるたびにゲージが 1 回光る（Ver.2.1）
  final int grewTick;

  /// 達成したちいさな目標の数（右はしの小さな入口に出す）
  final int achieved;

  /// いま出している目標の数
  final int goals;

  @override
  Widget build(BuildContext context) {
    final hi = pet.nextThreshold;
    final waiting = pet.branchPending;
    final stacked = _stackedLayout(context);
    // なかよし度
    final hearts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('なかよし', style: TextStyle(fontSize: 11)),
        Text(
          '${'♥' * pet.hearts}${'♡' * (5 - pet.hearts)}',
          style: const TextStyle(
            fontSize: 16,
            color: Color(0xFFEF6C8B),
            letterSpacing: 1,
          ),
        ),
      ],
    );
    // 狭い画面・大きい文字（Ver.2.1）：なかよし度と目標を上の段、そだちを下の段に。
    // 横 1 列のままだと、そだちの欄が細くなり、文字が縦に並んだり、はみ出したりする
    Widget layout({required Widget growth, required Widget goal}) => stacked
        ? Column(
            key: const Key('status-card-stacked'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 並びきらないほど大きい文字では、目標を次の行へ
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  children: [hearts, goal],
                ),
              ),
              const SizedBox(height: 6),
              growth,
            ],
          )
        : Row(
            children: [
              hearts,
              const SizedBox(width: 16),
              Expanded(child: growth),
              const SizedBox(width: 10),
              goal,
            ],
          );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: _Glass(
        child: layout(
          // そだち（育成エネルギー）
          growth: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 文字がとても大きいときは 2 行になる（横にはみ出さない）
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 6,
                  children: [
                    Text(
                      pet.nearGrowth ? 'そだち　もうすぐ！' : 'そだち',
                      style: const TextStyle(fontSize: 11),
                    ),
                    Text(
                      waiting
                          ? '進化を待っています'
                          : '${fmtNumber(pet.energy)} / ${fmtNumber(hi)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              GrowPulse(
                key: ValueKey('grow-$grewTick'),
                active: grewTick > 0,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: pet.stageProgress,
                    minHeight: 8,
                    color: const Color(0xFF8CC26B),
                    backgroundColor: Colors.black12,
                  ),
                ),
              ),
            ],
          ),
          // ちいさな目標への入口（きろく の下と同じ一覧）
          goal: InkWell(
            key: const Key('home-achievements'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AchievementsScreen()),
            ),
            child: Tooltip(
              message: 'ちいさな目標',
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: stacked
                    // 2 段のとき：横に並べる（縦に 3 行積まない）
                    ? Text.rich(
                        TextSpan(
                          children: [
                            const TextSpan(
                              text: '🏆 ',
                              style: TextStyle(fontSize: 16),
                            ),
                            TextSpan(text: '目標 $achieved/$goals'),
                          ],
                        ),
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('🏆', style: TextStyle(fontSize: 16)),
                          // トロフィーだけでは何の入口か分かりにくいので短い文字を添える
                          const Text(
                            '目標',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            '$achieved/$goals',
                            style: const TextStyle(fontSize: 10),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 呼びかけの帯の中身
@immutable
class _Call {
  const _Call(this.icon, this.text, {this.event});
  final IconData icon;
  final String text;

  /// 強調する用件（成長先の選択・たまご）
  final HomeEvent? event;
}

class _CallToAction extends ConsumerWidget {
  const _CallToAction({
    required this.icon,
    required this.text,
    required this.onTap,
    this.event,
    this.canStart = false,
    this.canContinue = false,
    this.check,
  });
  final IconData icon;
  final String text;
  final VoidCallback onTap;
  final HomeEvent? event;
  final bool canStart;
  final bool canContinue;
  final bool Function()? check;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = event?.key;
    // 押して中を見るまでは、静かな「！」（光りおわったあとも残る）
    final mark =
        key != null &&
        AttentionRules.showMark(
          ref.watch(attentionProvider.select((m) => m[key])),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: AttentionGlow(
        eventKey: key,
        canStart: canStart,
        canContinue: canContinue,
        check: check,
        child: Semantics(
          liveRegion: true,
          child: Material(
            key: const Key('home-call'),
            color: const Color(0xFFFFF1C9),
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    if (mark)
                      Semantics(
                        label: '新しいお知らせ',
                        child: Container(
                          key: const Key('home-call-mark'),
                          width: 24,
                          height: 24,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
                            color: Color(0xFFEF7A3C),
                            shape: BoxShape.circle,
                          ),
                          child: const Text(
                            '!',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      )
                    else
                      Icon(icon, color: const Color(0xFFC98A12)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        text,
                        maxLines: linesFor(context, 2),
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends ConsumerWidget {
  const _ActionRow({
    required this.onFeed,
    required this.onWarm,
    required this.warmed,
    required this.onSouvenir,
    required this.hasSouvenirs,
    required this.onWatchRewarded,
  });
  final VoidCallback onFeed;

  /// たまごのとき：ごはんの場所に「あたためる」を出す。null ならごはん
  final VoidCallback? onWarm;

  /// きょう、もうあたためた（うすく出す。押すと、ことばで返す）
  final bool warmed;
  final Future<void> Function() onSouvenir;
  final bool hasSouvenirs;
  final Future<void> Function() onWatchRewarded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final foods = ref.watch(inventoryProvider).fold(0, (n, i) => n + i.count);
    final remaining = ref.watch(adRewardsRemainingProvider);
    final pets = PetCare.raising(ref.watch(petsProvider));
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Row(
        children: [
          if (onWarm case final warm?)
            _RoundAction(
              key: const Key('egg-warm'),
              emoji: '🧣',
              label: warmed ? 'あたため済み' : 'あたためる',
              badge: warmed ? null : '1',
              dim: warmed,
              onTap: warm,
            )
          else
            _RoundAction(
              emoji: '🍙',
              label: 'ごはん',
              badge: foods > 0 ? '$foods' : null,
              onTap: onFeed,
            ),
          _RoundAction(
            emoji: '🎁',
            label: 'おみやげ',
            badge: hasSouvenirs ? '!' : null,
            onTap: () async {
              if (!hasSouvenirs) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('いまは新しいおみやげはありません。歩くと届きます')),
                );
                return;
              }
              await onSouvenir();
            },
          ),
          if (AdConfig.adsEnabled)
            _RoundAction(
              emoji: '🎬',
              label: '動画で食材',
              badge: remaining > 0 ? '$remaining' : null,
              enabled: remaining > 0,
              onTap: onWatchRewarded,
            ),
          _RoundAction(
            emoji: '🐾',
            label: 'なかま',
            badge: pets > 1 ? '$pets' : null,
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const PetsScreen())),
          ),
        ],
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({
    super.key,
    required this.emoji,
    required this.label,
    required this.onTap,
    this.badge,
    this.enabled = true,
    this.dim = false,
  });
  final String emoji;
  final String label;
  final VoidCallback onTap;
  final String? badge;
  final bool enabled;

  /// うすく出すが、押せる（済んだことを、押したときにことばで返す）
  final bool dim;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Opacity(
      opacity: enabled && !dim ? 1 : 0.45,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.92),
                      shape: BoxShape.circle,
                      boxShadow: const [
                        BoxShadow(color: Colors.black12, blurRadius: 4),
                      ],
                    ),
                    // 丸の中の絵文字は、文字を大きくしても丸からはみ出さないように固定
                    child: Text(
                      emoji,
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(fontSize: 26),
                    ),
                  ),
                  if (badge != null)
                    Positioned(
                      right: -4,
                      top: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF6C5B),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          badge!,
                          // 大きくしすぎると、絵文字を隠してしまう
                          textScaler: MediaQuery.textScalerOf(
                            context,
                          ).clamp(maxScaleFactor: 1.3),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// ごはんを選ぶ（[petId]：開いたときに決めた、あげる子）
class _FeedSheet extends ConsumerWidget {
  const _FeedSheet({required this.petId});
  final String petId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inv = ref.watch(inventoryProvider);
    final pet = petById(ref.watch(petsProvider), petId);
    // その子がいない（島へ送り出した など）：ほかの子のごはんには替えない
    if (pet == null) return const SizedBox(height: 40);
    final speciesId = pet.speciesId;
    // たまごは おなかがすかない
    final showFull = pet.satiety != null && pet.stage != GrowthStage.egg;
    final now = AppClock.now();
    if (inv.isEmpty) {
      // 食材がないときこそ、手に入れ方を見られるように（Ver.2.1）
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('食材がありません。おさんぽして見つけよう！', textAlign: TextAlign.center),
              const SizedBox(height: 8),
              _FoodGuideLinks(speciesId: speciesId),
            ],
          ),
        ),
      );
    }
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'なにをあげる？',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            AppetiteNotice(pet: pet),
            FirstHint(topic: HelpTopics.food),
            Text(
              'ごはんでも 少し育ちます（1日 ${fmtNumber(FoodGrowth.dailyCap)} まで・'
              'きょう あと ${fmtNumber(FoodGrowth.leftToday(pet))}）。'
              'いちばん育つのは おさんぽ！',
              key: const Key('feed-growth-note'),
              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              textAlign: TextAlign.center,
            ),
            if (FoodTastes.favorite(speciesId) case final fav?)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '♥ ${SpeciesCatalog.byId(speciesId).name}は '
                  '${findFoodById(fav)?.name ?? fav}が だいすき（なかよし度と そだちが 少し多く上がる）',
                  style: TextStyle(fontSize: 11, color: Colors.pink.shade400),
                  textAlign: TextAlign.center,
                ),
              ),
            _FoodGuideLinks(speciesId: speciesId),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final item in inv)
                  // 2 行目に 満腹・そだち（長い「きょうは おしまい」でも切れない。Ver.2.1）。
                  // 標準のチップは高さが決まっていて 2 行目が見えないため、同じ見た目の札にする
                  FoodChoice(
                    key: Key('feed-chip-${item.foodId}'),
                    emoji: foodEmoji(item.foodId),
                    title:
                        '${findFoodById(item.foodId)?.name ?? item.foodId} ×${item.count}'
                        '${_tasteMark(FoodTastes.of(speciesId, item.foodId))}',
                    effects: _chipEffects(
                      full: showFull
                          ? Satiety.foodGain(speciesId, item.foodId)
                          : null,
                      growth: FoodGrowth.label(
                        FoodGrowth.forPet(pet, item.foodId, now),
                      ),
                    ),
                    onPressed: () => Navigator.pop(context, item.foodId),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 食材の「手に入れ方」への入口（Ver.2.1）。だいすきな物を先に、目立たせて並べる。
/// 押すと [showFoodGuide]（もちもの・図鑑からも使える共通の小窓）
class _FoodGuideLinks extends StatelessWidget {
  const _FoodGuideLinks({required this.speciesId});
  final String speciesId;

  @override
  Widget build(BuildContext context) {
    final fav = FoodTastes.favorite(speciesId);
    final foods = [
      ?findFoodById(fav ?? ''),
      for (final f in allFoods)
        if (f.id != fav) f,
    ];
    final small = TextStyle(fontSize: 12, color: Colors.blue.shade700);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 2,
        children: [
          Text(
            '手に入れ方：',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
          ),
          for (final f in foods)
            TextButton(
              key: Key('food-guide-${f.id}'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              onPressed: () => showFoodGuide(context, f),
              child: Text(
                '${foodEmoji(f.id)}${f.name}${f.id == fav ? ' ♥' : ''}',
                style: f.id == fav
                    ? small.copyWith(fontWeight: FontWeight.w700)
                    : small,
              ),
            ),
        ],
      ),
    );
  }
}

/// ごはんの札の 2 行目（満腹・そだち）。どちらもなければ null（1 行の札）
String? _chipEffects({int? full, String? growth}) {
  final parts = [?(full == null ? null : '満腹 +$full'), ?growth];
  return parts.isEmpty ? null : parts.join('　');
}

/// ごはんを選ぶ札（Ver.2.1）。チップと同じ見た目で、2 行目に効きめを出す。
/// 文字が大きい・幅が狭いときは、行の中で折り返す（切らない）
@visibleForTesting
class FoodChoice extends StatelessWidget {
  const FoodChoice({
    super.key,
    required this.emoji,
    required this.title,
    required this.onPressed,
    this.effects,
  });

  final String emoji;
  final String title;
  final String? effects;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 読み上げでは、標準のチップと同じく「ボタン」と伝える
    return Semantics(
      button: true,
      child: Material(
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(emoji, style: const TextStyle(fontSize: 18)),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 14,
                            color: scheme.onSurface,
                          ),
                        ),
                        if (effects case final e?)
                          Text(
                            e,
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 食材の好みの目印（ふつうは何も付けない）
String _tasteMark(FoodTaste t) => switch (t) {
  FoodTaste.love => '  ♥だいすき',
  FoodTaste.meh => '  ちょっとにがて',
  FoodTaste.normal => '',
};

/// 使用中のどうぐ（ホームの上に小さく、残りの歩数・回数）
class _BoostChips extends ConsumerWidget {
  const _BoostChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // いまのパートナーに効いている物だけ。ほかの子に使って止まっている効果は「もちもの → どうぐ」に出る
    // （島へ送り出した子とパートナーの両方に同じどうぐを使えるので、ここに全部出すと同じ物が並ぶ）
    final partner = ref.watch(growthProvider.select((p) => p.id));
    final boosts = [
      for (final b in ref.watch(boostsProvider))
        if (!b.ended && (b.petId == null || b.petId == partner)) b,
    ];
    if (boosts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 12, right: 12),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final b in boosts)
            Container(
              key: Key('boost-chip-${b.itemId}'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFF2C94C)),
              ),
              child: Text(
                '${b.item?.emoji ?? '✨'} ${boostRemainingText(b)}',
                style: const TextStyle(fontSize: 11, color: Color(0xFF5A4A1E)),
              ),
            ),
        ],
      ),
    );
  }
}
