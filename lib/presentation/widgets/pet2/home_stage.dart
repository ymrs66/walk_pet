import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/island/island.dart';
import '../../../domain/pets/face_whim.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/home_life.dart';
import '../../../domain/pets/mood.dart';
import '../../../domain/pets/idle_talk.dart';
import '../../../domain/pets/personality.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/scene.dart';
import '../../../domain/pets/species.dart';
import '../../providers/growth_providers.dart';
import '../../screens/game/idle_behavior.dart';
import 'day_background.dart';
import 'home_actor.dart';
import 'home_critters.dart';
import 'home_sky.dart';
import 'lively_pet.dart';
import 'pet_sprite.dart';

/// 開発メニューからの「すぐに見る」
class HomeLifeDevRequest {
  const HomeLifeDevRequest(this.seq, this.what);
  final int seq;

  /// [HomeMove]・[PetGesture]・[FaceWhim]・[Critter]・[VisitPlay]・`'cloud'`・`'visit'`（おまかせ）
  final Object what;
}

final homeLifeDevProvider = StateProvider<HomeLifeDevRequest?>((ref) => null);

/// ホームの外側（HomeTab）から、舞台に伝えること
class HomeStageController {
  _HomeStageState? _state;

  /// 主役の場所・向き（吹き出しが付いていくため、外側も見る）
  final actor = HomeActor();

  /// 操作があった：いまの移動をやめて、その場で反応できるようにする
  void halt() => _state?._halt();

  /// 座っていれば、[d] のあいだ座ったままでいる（あくび・おひるねで、わざわざ立ち上がらない）。
  /// 座っていなければ何もせず false
  bool stayDown(Duration d) => _state?._stayDown(d) ?? false;

  /// 遊びに来ている子（確認用）
  String? get guestId => _state?._guest?.pet.id;
  VisitPlay? get play => _state?._guest?.plan.play;
  Critter? get critter => _state?._flight?.kind;

  /// コマ送りをしているか（確認用。何もないときは止まる）
  bool get ticking => _state?._ticker.isActive ?? false;

  /// 行動のタイマーが動いているか（確認用）
  bool get alive => _state?._move.running ?? false;
}

class _Guest {
  _Guest(this.pet, this.plan, this.side);
  PetGrowth pet;
  final VisitPlan plan;

  /// どちら側から来たか
  final double side;
  final actor = HomeActor();
  final control = LivelyPetController();
  String? line;

  /// 距離のある子との、ぎこちない時間に入ったか
  bool tense = false;
}

/// ホームの舞台（Phase 6-6）：パートナーが歩きまわり、生き物や仲間が来る場所。
///
/// 何をするかは [HomeLife]・[VisitRules]（domain）が決める。ここは順番に動かして描くだけ。
///
/// - **保存しない。** なかよし度・満腹度・パートナーの選択・歩数には触れない
/// - ユーザーの操作（なでる・ごはん）・進化・広告・ダイアログが優先（[canAct] が false の間は始めない）
/// - [active] が false（ほかのタブ・裏・全画面広告）では、タイマーもコマ送りも止める
/// - 何も動いていないときは、自分のコマ送りを止める
/// - 動きを減らす設定では歩かない・生き物を出さない。仲間は、その場にふわっと現れるだけ
class HomeStage extends ConsumerStatefulWidget {
  const HomeStage({
    super.key,
    required this.controller,
    required this.sky,
    required this.petControl,
    required this.pet,
    required this.expression,
    required this.sleeping,
    required this.drowsy,
    required this.size,
    required this.phase,
    required this.active,
    required this.canAct,
    required this.onPat,
    required this.onCall,
    required this.onSay,
    this.mood = PetMood.normal,
    this.busy,
    this.quiet,
  });

  final HomeStageController controller;
  final HomeSkyController sky;
  final LivelyPetController petControl;
  final PetGrowth pet;
  final PetExpression expression;
  final bool sleeping;
  final bool Function() drowsy;
  final double size;
  final DayPhase phase;
  final bool active;
  final bool Function() canAct;

  /// いまの機嫌。自分からするふるまいを、これに合わせる（[MoodManner]）
  final PetMood mood;

  /// 食べている最中など、呼ばれてもその場を離れないとき
  final bool Function()? busy;

  /// ひとこと・反応が出ていないか（出ている間は、ふとした表情をはさまない）
  final bool Function()? quiet;

  /// ペットをなでた
  final VoidCallback onPat;

  /// 地面をタップして呼んだ
  final VoidCallback onCall;

  /// パートナーのひとこと（吹き出しは外側が出す）
  final void Function(String line) onSay;

  @override
  ConsumerState<HomeStage> createState() => _HomeStageState();
}

class _HomeStageState extends ConsumerState<HomeStage>
    with SingleTickerProviderStateMixin {
  final _rand = math.Random();
  final _front = ValueNotifier(0);
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;

  late final _gesture = _scheduler(
    _gestureBeat,
    HomeLife.gestureMin,
    HomeLife.gestureMax,
    const Duration(seconds: 2),
  );
  late final _move = _scheduler(
    _moveBeat,
    HomeLife.moveMin,
    HomeLife.moveMax,
    const Duration(seconds: 3),
  );
  late final _critter = IdleScheduler(
    canRun: () => widget.canAct() && _flight == null && _guest == null,
    onBeat: () => _startCritter(),
    gap: () => _gap(HomeLife.critterMin, HomeLife.critterMax),
    retry: () => const Duration(seconds: 5),
  );
  late final _whims = IdleScheduler(
    canRun: () =>
        _calm && !widget.sleeping && !_napping && !_egg && _guest == null,
    onBeat: _whimBeat,
    gap: () => _gap(FaceWhims.gapMin, FaceWhims.gapMax),
    retry: () => const Duration(seconds: 3),
  );
  late final _visit = IdleScheduler(
    canRun: () =>
        widget.canAct() &&
        _guest == null &&
        _flight == null &&
        !_napping &&
        !_actor.acting,
    onBeat: () => _startVisit(),
    gap: () {
      // まだ 1 回も来ていないときは、早めに（タブを行き来しても、待ち直しが長くならない）
      return _lastGuest == null
          ? _gap(HomeLife.firstVisitMin, HomeLife.firstVisitMax)
          : _gap(HomeLife.visitMin, HomeLife.visitMax);
    },
    retry: () => const Duration(seconds: 4),
  );

  IdleScheduler _scheduler(
    VoidCallback beat,
    Duration min,
    Duration max,
    Duration retry,
  ) => IdleScheduler(
    canRun: () => widget.canAct() && _free,
    onBeat: beat,
    gap: () => _gap(min, max, scale: HomeLife.temper(_who).gap * _manner.gap),
    retry: () => retry,
  );

  Duration _gap(Duration min, Duration max, {double scale = 1}) =>
      HomeLife.gapFor(_rand, min, max, scale: scale) ~/
      (ref.read(idleFastProvider) ? 4 : 1);

  HomeActor get _actor => widget.controller.actor;
  Personality get _who => Personalities.of(widget.pet.speciesId);
  MoodManner get _manner => MoodManner.of(widget.mood);
  Closeness get _close => Closeness.of(widget.pet.affinity);
  bool get _egg => widget.pet.stage == GrowthStage.egg;
  bool get _napping => widget.petControl.napping;
  bool get _reduced => MediaQuery.of(context).disableAnimations;

  /// パートナーが、自分から動いてよいか
  bool get _free =>
      !widget.sleeping &&
      !_napping &&
      !_egg &&
      !_reduced &&
      _guest == null &&
      !_actor.acting;

  /// ふとした表情を見せてよいか（走りまわっている間は、その顔のまま）
  bool get _calm =>
      widget.canAct() &&
      (widget.quiet?.call() ?? true) &&
      !_actor.running &&
      // 出している最中・消えた直後に、つなげて長くしない
      widget.petControl.whimFace == null &&
      !(_whimRest?.isActive ?? false);

  /// ふとした表情のあと、つぎまで必ずあける時間
  static const _whimGap = Duration(seconds: 3);
  Timer? _whimRest;

  FaceWhim? _lastWhim;
  int _stays = 0;

  /// 機嫌がなおったばかり（つぎは、にこっとする）
  bool _better = false;

  PetGesture? _lastGesture;
  HomeMove? _lastMove;
  CritterFlight? _flight;
  _Guest? _guest;
  String? _lastGuest;
  final _visitTimers = <Timer>[];

  /// 地面をタップした場所と、出してからの時間（0〜1）
  Offset? _markAt;
  double _markT = 0;

  double _width = 360;
  double _height = 200;

  @override
  void initState() {
    super.initState();
    widget.controller._state = this;
    _actor.onGesture = widget.petControl.gesture;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
    if (_reduced) {
      _flight = null;
      _toCenter();
    }
  }

  @override
  void didUpdateWidget(HomeStage old) {
    super.didUpdateWidget(old);
    widget.controller._state = this;
    if (old.pet.id != widget.pet.id) {
      // 見る子が変わった（切り替え・相棒の交代）：前の子の場所・お客さんを持ち越さない
      _removeGuest();
      _toCenter();
      _lastWhim = null;
      _stays = 0;
    }
    if (!old.sleeping && widget.sleeping) _halt();
    // はしゃいでいる途中で、はしゃげない状態になった
    if (old.mood != widget.mood && _actor.running && !_manner.playful) _halt();
    if (old.mood != widget.mood) {
      _better = FaceWhims.recovered(old.mood, widget.mood);
      _lastWhim = null;
      _whimRest?.cancel();
      // 反応・ひとことが終わってから
      if (_better) _whims.soon(const Duration(seconds: 1));
    }
    if (old.active != widget.active) _sync();
  }

  /// まんなかへ（作り直しの途中では知らせられないので、つぎのコマで）
  void _toCenter() {
    if (_actor.u == 0 && _actor.depth == 0 && !_actor.acting) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _actor.place(0, depth: 0);
    });
  }

  /// 歩く速さ・足ぶみを、大きさと種族に合わせる
  void _setPace(HomeActor a, PetGrowth p, double size) {
    final idle = DreamForm.idleOf(p.speciesId, p.form);
    final v = HomeLife.speed(idle, p.stage, Personalities.of(p.speciesId));
    final cadence = _has(p, PetExpression.walk) && _has(p, PetExpression.walk2)
        // 歩きの絵：前の足と後ろの足の間（体の大きさの約 0.2 倍）を 2 歩で進む。足がすべって見えない
        ? (idle == IdleStyle.float ? _floatStep : v / _stepLength)
        : switch (idle) {
            IdleStyle.waddle => 2.8,
            IdleStyle.hop => 2.3,
            IdleStyle.roll => 2.0,
            IdleStyle.sway => 2.0,
            IdleStyle.float => 1.5,
          };
    final slow = p.id == widget.pet.id ? _manner.pace : 1.0;
    a.setPace(v * slow * size / math.max(1, _range(p, size)), cadence * slow);
  }

  /// 歩きの絵 1 枚で進む長さ（体の大きさの何倍か）
  static const _stepLength = 0.1;

  /// 浮いて進むすがた（妖精）が、2 枚の絵を入れ替える速さ（1 秒に）。足で進まないので、ゆっくり
  static const _floatStep = 1.4;

  bool _has(PetGrowth p, PetExpression x) =>
      ref
          .read(petAssetCatalogProvider)
          .valueOrNull
          ?.has(p.speciesId, p.stage, p.branch, x, form: p.form) ??
      false;

  void _sync() {
    final all = [_gesture, _move, _critter, _whims];
    for (final s in all) {
      widget.active && !_reduced ? s.start() : s.stop();
    }
    if (widget.active) {
      _visit.start();
      _run();
    } else {
      _visit.stop();
      _ticker.stop();
    }
  }

  // ---- コマ送り（動くものがあるときだけ） ----

  bool get _busy =>
      _actor.busy ||
      _flight != null ||
      _markAt != null ||
      (_guest?.actor.busy ?? false);

  void _run() {
    if (!mounted || !widget.active || _ticker.isActive || !_busy) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration now) {
    // 止まっていたあとに一気に進まない
    final dt = math.min(0.05, (now - _last).inMicroseconds / 1e6);
    _last = now;
    if (_actor.busy) _actor.tick(dt);
    final g = _guest?.actor;
    if (g != null && g.busy) g.tick(dt);
    var front = false;
    if (_flight case final f?) {
      f.t += dt;
      if (f.done) _flight = null;
      front = true;
    }
    if (_markAt != null) {
      _markT += dt / 0.6;
      if (_markT >= 1) _markAt = null;
      front = true;
    }
    if (front) _front.value++;
    if (!_busy) _ticker.stop();
  }

  void _halt() {
    _actor.halt();
    _run();
  }

  bool _stayDown(Duration d) {
    if (!_actor.resting || !_has(widget.pet, PetExpression.sit)) return false;
    _act([
      Sit(d.inMilliseconds / 1000 + 0.6),
      const Pause(0.6),
      const Gesture(PetGesture.stretch),
    ]);
    return true;
  }

  void _act(List<ActStep> steps) {
    if (!mounted || _reduced || _egg || widget.sleeping || _napping) return;
    _actor.run(steps);
    _run();
  }

  // ---- ふとした表情（Phase 6-8） ----

  void _whimBeat() {
    final w = _better
        ? FaceWhims.relief(widget.mood)
        : FaceWhims.pick(
            _rand,
            mood: widget.mood,
            personality: _who,
            closeness: _close,
            time: IdleTime.values[widget.phase.index],
            last: _lastWhim,
            stays: _stays,
          );
    _better = false;
    if (w == FaceWhim.stay) {
      _stays++;
      return;
    }
    _stays = 0;
    _lastWhim = w;
    _show(w);
  }

  void _show(FaceWhim w) {
    final hold = HomeLife.gapFor(_rand, FaceWhims.holdMin, FaceWhims.holdMax);
    widget.petControl.whim(w.face!, hold);
    _whimRest?.cancel();
    _whimRest = Timer(hold + _whimGap, () {});
  }

  // ---- しぐさ・移動 ----

  void _gestureBeat() {
    final g = _lastGesture = HomeLife.gesture(
      _rand,
      _who,
      _close,
      last: _lastGesture,
      drowsy: widget.drowsy(),
      mood: widget.mood,
    );
    _act([Gesture(g)]);
  }

  void _moveBeat() {
    final m = _lastMove = HomeLife.move(
      _rand,
      _who,
      _close,
      last: _lastMove,
      drowsy: widget.drowsy(),
      mood: widget.mood,
      canSit: _has(widget.pet, PetExpression.sit),
    );
    _act(_script(m));
  }

  /// いまの場所から離れた、行き先
  double _farFrom(double u) {
    final to =
        u + (_rand.nextBool() ? 1 : -1) * (0.6 + _rand.nextDouble() * 0.7);
    if (to.abs() <= 1) return to;
    // はみ出すときは反対側へ。一歩だけ出て止まらないよう、まんなかからは離す
    return (u > 0 ? -1 : 1) * (0.35 + _rand.nextDouble() * 0.55);
  }

  List<ActStep> _script(HomeMove m) {
    final u = _actor.u;
    final look = Gesture(
      _rand.nextBool() ? PetGesture.lookAround : PetGesture.tilt,
    );
    switch (m) {
      case HomeMove.stroll:
        return [
          WalkTo(_farFrom(u), depth: _rand.nextDouble() * 0.5),
          const Pause(0.4),
          look,
        ];
      case HomeMove.pace:
        final to = _farFrom(u);
        return [
          WalkTo(to),
          const Pause(0.5),
          const Gesture(PetGesture.lookAround),
          const Pause(0.4),
          WalkTo((u + to) / 2, depth: 0),
        ];
      case HomeMove.dash:
        final to = u > 0 ? -0.95 : 0.95;
        return [
          const Gesture(PetGesture.crouch),
          WalkTo(to, depth: 0.3, speed: 2.4),
          const Pause(0.2),
          WalkTo(-to * 0.8, depth: 0.1, speed: 2.4),
          const Pause(0.5),
          const Gesture(PetGesture.hop),
        ];
      case HomeMove.comeClose:
        return [
          WalkTo((_rand.nextDouble() - 0.5) * 0.3, depth: 0, speed: 1.15),
          const Pause(0.3),
          if (_close.index >= Closeness.friend.index && _manner.warm)
            Do(() {
              if (widget.canAct()) {
                widget.petControl.emote('♥', Colors.pinkAccent);
                // 甘える：そばへ来て、にっこり
                final w = FaceWhims.onArrive(widget.mood, _close);
                if (w != null && _calm) {
                  _show(w);
                  _whims.restart(); // つづけて変えない
                }
              }
            }),
          Gesture(
            _manner.playful && _rand.nextBool()
                ? PetGesture.hop
                : PetGesture.tilt,
          ),
        ];
      case HomeMove.wanderOff:
        return [
          WalkTo(_farFrom(u), depth: 1, speed: 0.85),
          const Pause(1),
          const Gesture(PetGesture.lookUp),
          const Pause(1.5),
        ];
      case HomeMove.turnAround:
        final f = _actor.facing >= 0 ? 1.0 : -1.0;
        return [Face(-f), const Pause(0.8), look, const Pause(0.6), Face(f)];
      case HomeMove.sit:
        // 座った絵がないすがた（開発メニューから呼んだとき）：身をかがめるだけ
        if (!_has(widget.pet, PetExpression.sit)) {
          return const [Gesture(PetGesture.crouch)];
        }
        final rest = HomeLife.gapFor(_rand, HomeLife.sitMin, HomeLife.sitMax);
        return [
          if (_actor.depth > 0.3) WalkTo(u, depth: 0.1),
          const Pause(0.3),
          Sit(rest.inMilliseconds / 1000),
          const Pause(0.6),
          const Gesture(PetGesture.stretch),
        ];
    }
  }

  // ---- 地面をタップして呼ぶ ----

  double get _feet => _height - widget.size * 0.12;

  /// 左右に動ける幅の半分。体が画面の端からはみ出さない
  double _range(PetGrowth p, double size) =>
      (_width / 2 - size * _body(p) / 2 - 6).clamp(0.0, size * 1.3);

  /// 絵の中の、体の横幅（画像の実寸から。大きめに見る）
  static double _body(PetGrowth p) => p.stage.index <= GrowthStage.baby.index
      ? 0.52
      : switch (p.speciesId) {
          'sanpodori' => 0.68,
          'ashipo' => 0.86,
          _ => 0.78,
        };

  void _onGround(Offset at) {
    if (!widget.active) return;
    _markAt = Offset(at.dx, math.max(at.dy, _feet - widget.size * 0.2));
    _markT = 0;
    _run();
    if (widget.busy?.call() ?? false) return; // 食べおわるまで待つ
    widget.onCall();
    if (widget.sleeping || _napping) return; // 寝かせておく
    if (_egg) return widget.petControl.gesture(PetGesture.sway);
    if (_reduced) {
      widget.petControl.emote('♪', const Color(0xFF6FB7E9), n: 1);
      return;
    }
    final range = _range(widget.pet, widget.size);
    var u = range <= 0
        ? 0.0
        : ((at.dx - _width / 2) / range).clamp(-1.0, 1.0).toDouble();
    // お客さんがいるときは、ぶつからないところまで
    if (_guest case final g?) {
      u = g.side > 0 ? math.min(u, 0) : math.max(u, 0);
    }
    final up = (_feet - at.dy) / (widget.size * 0.07);
    final depth = up > 6 ? _actor.depth : up.clamp(0.0, 1.0).toDouble();
    final happy = _close.index >= Closeness.friend.index && _manner.warm;
    switch (HomeLife.call(_who, _close, mood: widget.mood)) {
      case CallResponse.run:
        _act([
          WalkTo(u, depth: depth, speed: 2),
          if (happy) Do(() => widget.petControl.emote('♥', Colors.pinkAccent)),
          const Gesture(PetGesture.hop),
        ]);
      case CallResponse.walk:
        _act([
          WalkTo(u, depth: depth, speed: 1.2),
          Gesture(happy ? PetGesture.nod : PetGesture.tilt),
        ]);
      case CallResponse.halfway:
        _act([
          const Gesture(PetGesture.tilt),
          WalkTo(
            _actor.u + (u - _actor.u) * 0.5,
            depth: math.max(depth, 0.4),
            speed: 0.9,
          ),
          const Gesture(PetGesture.lookAround),
        ]);
    }
  }

  // ---- 背景の生き物 ----

  void _startCritter([Critter? what]) {
    if (_reduced || _flight != null) return;
    final world = HomeWorld.of(widget.pet.speciesId);
    final c =
        what ??
        HomeLife.critter(_rand, IdleTime.values[widget.phase.index], world);
    if (c == Critter.shootingStar) {
      widget.sky.star();
    } else {
      _flight = CritterFlight(c, _rand, leafColor: world.leaf);
      _run();
    }
    if (_free && widget.canAct()) _act(_reactTo(c, _flight));
  }

  /// [x]（画面の横 −1〜1）を、パートナーの場所（u）に直す
  double _asU(double x) {
    final r = _range(widget.pet, widget.size);
    return r <= 0 ? 0 : (x * _width / 2 / r).clamp(-1.0, 1.0);
  }

  List<ActStep> _reactTo(Critter c, CritterFlight? f) {
    final side = f?.side ?? (_actor.u > 0 ? -1.0 : 1.0);
    const up = Gesture(PetGesture.lookUp);
    switch (HomeLife.react(_rand, _who, c, mood: widget.mood)) {
      case CritterReaction.ignore:
        return [const Pause(2), Face(side), const Gesture(PetGesture.nod)];
      case CritterReaction.stepBack:
        return [
          const Pause(1.5),
          Face(side),
          const Gesture(PetGesture.shiver),
          WalkTo(-side * 0.85, depth: 0.7, speed: 1.4),
          Face(side),
          const Gesture(PetGesture.lookAround),
          const Pause(1),
          const Gesture(PetGesture.lookAround),
        ];
      case CritterReaction.watch:
        return [
          Pause(c == Critter.shootingStar ? 0 : 1.6),
          Face(side),
          up,
          if (c == Critter.shootingStar)
            Do(() => widget.petControl.emote('✦', const Color(0xFFFFC94D))),
          const Pause(1.2),
          up,
          const Pause(0.8),
          Face(-side),
          up,
        ];
      case CritterReaction.chase:
        // 道すじは決まっているので、少し先の場所へ走っていく
        return [
          const Pause(1.6),
          Face(side),
          const Gesture(PetGesture.crouch),
          for (final t
              in c == Critter.leaf ? const [6.0] : const [6.5, 10.5]) ...[
            WalkTo(_asU(f!.at(t).dx), depth: 0.2, speed: 2),
            const Gesture(PetGesture.hop),
            const Pause(0.3),
            const Gesture(PetGesture.hop),
          ],
          Face(-side),
          const Gesture(PetGesture.tilt),
        ];
    }
  }

  // ---- 仲間が遊びに来る ----

  static const _guestScale = 0.74;
  double get _guestSize => widget.size * _guestScale;

  void _startVisit([VisitPlay? what]) {
    if (_guest != null) return;
    final pets = ref.read(petsProvider);
    final pet = VisitRules.pick(_rand, widget.pet.id, pets, last: _lastGuest);
    if (pet == null) return;
    final play =
        what ??
        VisitRules.play(
          _rand,
          host: _who,
          guest: Personalities.of(pet.speciesId),
          compat: IslandCatalog.compatOf(widget.pet.speciesId, pet.speciesId),
          asleep: widget.sleeping,
          mood: widget.mood,
          night: widget.phase.isDark,
        );
    final plan = VisitRules.plan(
      _rand,
      play: play,
      host: _who,
      guestName: pet.name,
      hostAsleep: widget.sleeping,
      mood: widget.mood,
    );
    _lastGuest = pet.id;
    widget.petControl.dropWhim();
    final side = _actor.u > 0 ? -1.0 : 1.0;
    final g = _Guest(pet, plan, side);
    g.actor.onGesture = g.control.gesture;
    _setPace(g.actor, pet, _guestSize);
    setState(() => _guest = g);
    if (_reduced) {
      // 歩かずに、となりに現れて、しばらくしたら帰る
      g.actor.place(side * 0.9, depth: 0.3);
      _after(1, () => _speak(g));
      _after(12, _removeGuest);
      return;
    }
    final range = math.max(1.0, _range(pet, _guestSize));
    final out = side * (_width / 2 + _guestSize * 0.6) / range;
    g.actor.place(out, depth: 0.35);
    final quiet = widget.sleeping || play == VisitPlay.keepDistance;
    g.actor.run([
      WalkTo(side * 0.8, depth: 0.35, speed: quiet ? 1 : 1.4),
      Face(-side),
      Do(() => _speak(g)),
      Gesture(quiet ? PetGesture.crouch : PetGesture.nod),
      const Pause(4.6),
      Do(() => _playWith(g, out)),
    ]);
    if (_hostAwake) {
      _act([
        const Pause(0.6),
        Face(side),
        WalkTo(
          -side * (play == VisitPlay.keepDistance ? 0.9 : 0.6),
          depth: play == VisitPlay.keepDistance ? 0.4 : 0,
        ),
        Face(side),
        const Gesture(PetGesture.tilt),
      ]);
    }
    _run();
  }

  /// いま、パートナーがうれしそうにしてよいか（なでた反応・食事の途中や、すねているときはしない）
  bool get _hostMerry => _hostAwake && widget.canAct() && _manner.warm;

  bool get _hostAwake => !widget.sleeping && !_napping && !_egg && !_reduced;

  void _after(double seconds, VoidCallback f) {
    _visitTimers.add(
      Timer(Duration(milliseconds: (seconds * 1000).round()), () {
        if (mounted) f();
      }),
    );
  }

  /// ひとことずつ。パートナーが先、少しおいてお客さん
  void _speak(_Guest g) {
    if (_guest != g) return;
    if (g.plan.play == VisitPlay.keepDistance) setState(() => g.tense = true);
    if (g.plan.hostLine.isNotEmpty && widget.canAct() && !widget.sleeping) {
      widget.onSay(g.plan.hostLine);
    }
    _after(2, () {
      if (_guest != g) return;
      setState(() => g.line = g.plan.guestLine);
      _after(4, () {
        if (_guest == g) setState(() => g.line = null);
      });
    });
  }

  /// いまの状態の顔。距離のある子といる間は、ごきげんでも笑わない
  /// （笑った顔で「きんちょうする」と言わない。帰るまで続ける）
  PetExpression get _face =>
      _guest?.tense == true && FaceWhims.isMerry(widget.expression)
      ? PetExpression.normal
      : widget.expression;

  /// 2 匹が同じ長さの動きをする（片方がユーザーに呼ばれたら、もう片方はそのまま続ける）
  void _playWith(_Guest g, double out) {
    if (_guest != g) return;
    final side = g.side;
    final host = widget.petControl, guest = g.control;
    const pink = Colors.pinkAccent, blue = Color(0xFF6FB7E9);
    const water = Color(0xFF6FA8DC);
    Do both(String s, Color c) => Do(() {
      guest.emote(s, c);
      if (_hostMerry) host.emote(s, c);
    });
    Do smile() => Do(() {
      guest.showExpression(PetExpression.happy);
      if (_hostMerry) host.showExpression(PetExpression.happy);
    });
    const hop = Gesture(PetGesture.hop);
    const beat = Pause(0.45);

    final List<ActStep> a, b; // a：パートナー、b：お客さん
    switch (g.plan.play) {
      case VisitPlay.jumpTogether:
        b = [
          smile(),
          both('♪', blue),
          for (var i = 0; i < 4; i++) ...const [hop, beat],
          const Pause(0.8),
          smile(),
          both('♥', pink),
          for (var i = 0; i < 2; i++) ...const [hop, beat],
          const Gesture(PetGesture.sway),
        ];
        a = [
          for (final s in b)
            if (s is! Do) s,
        ];
      case VisitPlay.tag:
        b = [
          smile(),
          hop,
          WalkTo(-side * 0.9, depth: 0.9, speed: 2.1),
          WalkTo(side * 0.9, depth: 0.2, speed: 2.1),
          const Pause(1),
          both('♪', blue),
          smile(),
          hop,
          hop,
        ];
        a = [
          const Gesture(PetGesture.crouch),
          WalkTo(side * 0.5, depth: 0.4, speed: 1.9),
          WalkTo(-side * 0.6, depth: 0, speed: 1.6),
          Face(side),
          hop,
          hop,
        ];
      case VisitPlay.humming:
        b = [
          for (var i = 0; i < 3; i++) ...[
            both('♪', blue),
            const Gesture(PetGesture.sway),
            const Pause(0.2),
          ],
          smile(),
          const Gesture(PetGesture.nod),
        ];
        a = [
          for (final s in b)
            if (s is! Do) s,
        ];
      case VisitPlay.gaze:
        b = [
          const Gesture(PetGesture.tilt),
          const Pause(1.4),
          Face(side),
          const Gesture(PetGesture.lookUp),
          const Pause(2),
          const Gesture(PetGesture.lookUp),
          Face(-side),
          const Gesture(PetGesture.nod),
        ];
        a = [
          const Pause(0.9),
          const Gesture(PetGesture.tilt),
          const Pause(0.5),
          const Gesture(PetGesture.lookUp),
          const Pause(2),
          const Gesture(PetGesture.lookUp),
          const Gesture(PetGesture.nod),
        ];
      case VisitPlay.napTogether:
        final d = widget.sleeping ? 14 : 10;
        b = [
          const Gesture(PetGesture.crouch),
          Do(() => guest.nap(Duration(seconds: d))),
          Pause(d + 0.6),
          const Gesture(PetGesture.stretch),
        ];
        a = [
          const Gesture(PetGesture.stretch),
          Do(() {
            if (_hostAwake && widget.canAct()) {
              host.nap(Duration(seconds: d - 1));
            }
          }),
          Pause(d - 0.4),
          const Gesture(PetGesture.stretch),
        ];
      case VisitPlay.keepDistance:
        b = [
          Do(() => guest.emote('…', const Color(0xFF8A8F99), n: 1)),
          const Gesture(PetGesture.crouch),
          Face(side),
          const Pause(1.4),
          const Gesture(PetGesture.lookAround),
          const Pause(0.6),
          Face(-side),
          const Gesture(PetGesture.nod),
        ];
        a = [
          WalkTo(-side, depth: 0.5, speed: 1.2),
          Do(() {
            if (_hostAwake && widget.canAct()) host.emote('💦', water, n: 1);
          }),
          Face(-side),
          const Gesture(PetGesture.shiver),
          const Pause(1.2),
          const Gesture(PetGesture.lookAround),
          Face(side),
          // さいごは、ぺこり（けんかにはしない）
          const Gesture(PetGesture.nod),
        ];
    }
    final calm = g.plan.play == VisitPlay.keepDistance;
    g.actor.run([
      ...b,
      const Pause(0.8),
      Face(side),
      WalkTo(out, depth: 0.35, speed: calm ? 1.1 : 1.3),
      Do(_removeGuest),
    ]);
    final fits =
        _manner.playful ||
        !const {VisitPlay.jumpTogether, VisitPlay.tag}.contains(g.plan.play);
    if (_hostAwake && widget.canAct() && fits) {
      _act([
        ...a,
        Face(side),
        const Pause(1),
        Gesture(calm || !_manner.playful ? PetGesture.stretch : PetGesture.hop),
      ]);
    }
    _run();
  }

  void _removeGuest() {
    for (final t in _visitTimers) {
      t.cancel();
    }
    _visitTimers.clear();
    final g = _guest;
    if (g == null) return;
    g.actor.halt();
    _guest = null;
    // コマ送りの途中・作り直しの途中で呼ばれても、つぎのコマで消す
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  // ---- 開発メニュー ----

  Timer? _devRetry;
  void _dev(Object what) {
    _devRetry?.cancel();
    if (!widget.canAct()) {
      _devRetry = Timer(const Duration(seconds: 1), () => _dev(what));
      return;
    }
    switch (what) {
      case final HomeMove m:
        _act(_script(m));
      case final PetGesture g:
        _act([Gesture(g)]);
      case final FaceWhim w:
        if (w != FaceWhim.stay) _show(w);
      case final Critter c:
        _flight = null;
        _startCritter(c);
      case final VisitPlay p:
        _removeGuest();
        _startVisit(p);
      case 'visit':
        _removeGuest();
        _startVisit();
      case 'cloud':
        widget.sky.cloud();
    }
  }

  @override
  void dispose() {
    if (widget.controller._state == this) widget.controller._state = null;
    _actor
      ..onGesture = null
      ..halt();
    for (final s in [_gesture, _move, _critter, _whims, _visit]) {
      s.stop();
    }
    for (final t in _visitTimers) {
      t.cancel();
    }
    _devRetry?.cancel();
    _whimRest?.cancel();
    _ticker.dispose();
    _front.dispose();
    super.dispose();
  }

  Widget _placed(HomeActor a, PetGrowth p, double size, Widget child) =>
      Positioned(
        bottom: 0,
        left: _width / 2 - size * 0.6,
        child: AnimatedBuilder(
          animation: a,
          child: child,
          builder: (context, child) {
            final d = a.depth.clamp(0.0, 1.0);
            return Transform.translate(
              offset: Offset(a.u * _range(p, size), -d * size * 0.07),
              child: Transform.scale(
                // 足もとを軸に、奥ほど少し小さく
                scale: 1 - 0.1 * d,
                alignment: const Alignment(0, 1 - 2 * 0.12 / 1.25),
                child: child,
              ),
            );
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    ref.listen(homeLifeDevProvider, (_, r) {
      if (r != null) _dev(r.what);
    });
    final g = _guest;
    if (g != null) {
      // いなくなった・ホームで見る子になったら、すぐ帰る（同じ子が 2 匹見えない）
      final now = ref
          .watch(petsProvider)
          .where((p) => p.id == g.pet.id && p.id != widget.pet.id)
          .firstOrNull;
      if (now == null) {
        _removeGuest();
      } else {
        g.pet = now;
      }
    }
    ref.watch(petAssetCatalogProvider); // 読み終わったら、歩く速さを決めなおす
    final guest = _guest;
    final stage = LayoutBuilder(
      builder: (context, box) {
        _width = box.maxWidth;
        _height = math.min(widget.size * 1.25, box.maxHeight);
        _setPace(_actor, widget.pet, widget.size);
        if (guest != null) _setPace(guest.actor, guest.pet, _guestSize);
        return SizedBox(
          width: _width,
          height: _height,
          child: TickerMode(
            // 広告・裏の間は、待機の動きも止める
            enabled: widget.active,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    key: const Key('home-ground'),
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTapUp: (d) => _onGround(d.localPosition),
                  ),
                ),
                if (guest != null)
                  _placed(
                    guest.actor,
                    guest.pet,
                    _guestSize,
                    _GuestView(
                      key: ValueKey('guest-${guest.pet.id}'),
                      guest: guest,
                      size: _guestSize,
                      fade: _reduced,
                    ),
                  ),
                _placed(
                  _actor,
                  widget.pet,
                  widget.size,
                  LivelyPet(
                    key: ValueKey(widget.pet.id),
                    pet: widget.pet,
                    expression: _face,
                    size: widget.size,
                    sleeping: widget.sleeping,
                    onTap: widget.onPat,
                    controller: widget.petControl,
                    tapHearts: false,
                    actor: _actor,
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: CritterPainter(
                          repaint: _front,
                          flight: () => _flight,
                          mark: () => _markAt == null
                              ? null
                              : (_markAt!, _markT.clamp(0.0, 1.0)),
                          petSize: widget.size,
                          feet: _feet,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    // 毎コマ動くのは、この中だけ。LayoutBuilder の中が動くと LayoutBuilder ごと描き直しに
    // なるので、境い目はその外に置く
    return RepaintBoundary(child: stage);
  }
}

/// 遊びに来ている子（吹き出しつき）。さわるとよろこぶだけ（なかよし度は変わらない）
class _GuestView extends StatelessWidget {
  const _GuestView({
    super.key,
    required this.guest,
    required this.size,
    required this.fade,
  });

  final _Guest guest;
  final double size;

  /// 動きを減らす設定：歩かずに、ふわっと現れる
  final bool fade;

  @override
  Widget build(BuildContext context) {
    final baby = guest.pet.stage.index <= GrowthStage.baby.index;
    final body = Stack(
      key: const Key('home-guest'),
      clipBehavior: Clip.none,
      alignment: Alignment.bottomCenter,
      children: [
        LivelyPet(
          pet: guest.pet,
          expression: PetExpression.normal,
          size: size,
          tapHearts: false,
          controller: guest.control,
          actor: guest.actor,
          onTap: () {
            guest.control
              ..showExpression(PetExpression.happy)
              ..gesture(PetGesture.hop)
              ..emote('♥', Colors.pinkAccent);
          },
        ),
        if (guest.line case final line?)
          Positioned(
            bottom: size * (baby ? 0.72 : 0.96),
            child: IgnorePointer(
              child: Container(
                key: const Key('guest-line'),
                constraints: BoxConstraints(
                  maxWidth: math.max(122, size * 1.1),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [
                    BoxShadow(color: Colors.black12, blurRadius: 4),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      guest.pet.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF7A8F6A),
                      ),
                    ),
                    Text(
                      line,
                      textAlign: TextAlign.center,
                      textScaler: MediaQuery.textScalerOf(
                        context,
                      ).clamp(maxScaleFactor: 1.2),
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF33402F),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
    if (!fade) return body;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 600),
      builder: (context, v, child) => Opacity(opacity: v, child: child),
      child: body,
    );
  }
}
