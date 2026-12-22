import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/face_whim.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/home_life.dart';
import '../../../domain/pets/idle_talk.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/personality.dart';
import '../../../domain/pets/species.dart';
import 'home_actor.dart';
import 'pet_sprite.dart';

/// 動くペット（Phase 2a）。画像がなくても Flutter の動きと記号で表情を出す。
///
/// - 待機：呼吸・種族ごとの動きの癖（[IdleStyle]）・ときどき首をかしげる
/// - タップ：ジャンプ（つぶれ・伸び）＋ハート
/// - ごはん：喜びのジャンプ 2 回＋ハート・光
/// - まばたき・ねむり：その表情の画像があるときだけ差し替える。ねむりは「Zz」の記号
/// - 歩く・座る：その画像があるすがただけ（Phase 6-6d）。よろこぶ・食べる・眠るなどの表情が先
/// - OS の「視差効果を減らす（アニメーションを減らす）」では動かさない
/// - アプリが裏に回ったら止める（電池のため）
class LivelyPet extends ConsumerStatefulWidget {
  const LivelyPet({
    super.key,
    required this.pet,
    required this.expression,
    this.size = 220,
    this.sleeping = false,
    this.onTap,
    this.controller,
    this.tapHearts = true,
    this.actor,
  });

  final PetGrowth pet;
  final PetExpression expression;
  final double size;
  final bool sleeping;
  final VoidCallback? onTap;
  final LivelyPetController? controller;

  /// タップしたらすぐ跳ねてハートを出す。false なら [onTap] の側で
  /// [LivelyPetController.react] を呼んで反応させる（Phase 4e：性格で反応が変わる）
  final bool tapHearts;

  /// ホームを歩きまわるとき（Phase 6-6）：向き・足ぶみをここから受け取る。場所（横・奥行き）は
  /// 置く側（HomeStage）が動かす。null なら、これまでどおりその場で動く
  final HomeActor? actor;

  @override
  ConsumerState<LivelyPet> createState() => _LivelyPetState();
}

/// 外から動きを起こす（ごはん・進化の後など）
class LivelyPetController {
  _LivelyPetState? _state;
  void celebrate({Duration? hold}) => _state?._celebrate(hold);

  /// 一時的な表情・おひるねを終わらせて、いまの状態の顔にもどす（演出が終わった・替わった）
  void settle() => _state?._settle();

  /// ごほうび（食材・おみやげ）をもらったときの大よろこび：
  /// うれしい顔を長めに・2 回ジャンプ・ハートとキラキラを多め・うしろが光る
  void cheer({Duration? hold}) => _state?._cheer(hold);
  void hop() => _state?._jump(hearts: true);

  /// たまごをあたためた（Ver.2.1）：うしろがほんのり光って、ことこと揺れる。
  /// 動きを減らす設定では、何も動かさない（ことばと「そだち +N」だけ）
  void warmGlow() => _state?._warmGlow();

  /// ごはん：食べる絵があれば先に見せて（[eatFor]）、食べおわったら [then] の反応をする。
  /// 食べる絵がなければ、すぐに [then]（Phase 5。絵が届けば、そのまま出るようになる）
  void eat(VoidCallback then) {
    final s = _state;
    s == null ? then() : s._eat(then);
  }

  /// 食べる絵があるか・その絵を出す（つづきの反応は、演出の係が決める）
  bool get canEat => _state?._has(PetExpression.eat) ?? false;
  void chew(Duration hold) => _state?._mood(PetExpression.eat, hold);

  static const eatFor = Duration(milliseconds: 1400);

  /// なでたときの反応（Phase 4e）。表情・記号・動きを反応ごとに変える
  /// [hold]：その表情を続ける長さ（セリフと同じ長さにする）
  void react(PatReaction r, {Duration? hold}) => _state?._react(r, hold);

  /// しばらく表情を変える（苦手な食材の困り顔など）
  void showExpression(PetExpression x, {String? symbol, Duration? hold}) =>
      _state?._mood(
        x,
        hold ?? const Duration(milliseconds: 2400),
        symbol: symbol,
      );

  /// 自発的なふるまい（Phase 4g）。1 回だけ動く（ずっと動き続けるものはない）
  void idle(IdleMotion m, {Duration? hold}) => _state?._idleMotion(m, hold);

  /// ふとした表情（Phase 6-8。[FaceWhims]）。いまの状態の顔の代わりに [d] のあいだ出す。
  /// 歩く・座る・まばたきは そのまま。反応・ひとことが始まったら、すぐやめる
  void whim(PetExpression x, Duration d) => _state?._whim(x, d);
  void dropWhim() => _state?._dropWhim();

  /// いま出している、ふとした表情（確認用）
  PetExpression? get whimFace => _state?._whimX;

  /// 小さなしぐさ（Phase 6-6）。1 回だけ
  void gesture(PetGesture g) => _state?._gesture(g);

  /// 記号を出す（♪・♥ など）
  void emote(String symbol, Color color, {int n = 1}) =>
      _state?._emit(symbol, n, color);

  /// [d] のあいだ、うとうとする（さわると起きる）
  void nap(Duration d) => _state?._nap(d);

  /// おひるね中か（確認用）
  bool get napping => _state?._napping ?? false;
}

class _Particle {
  _Particle(this.symbol, this.dx, this.color, this.start);
  final String symbol;
  final double dx;
  final Color color;
  final Duration start;
}

class _LivelyPetState extends ConsumerState<LivelyPet>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _idle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );
  late final AnimationController _jumpC = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  late final AnimationController _fx = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  late final AnimationController _tilt = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  /// いやいや（困り・怒りで左右にふるえる）
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
  );

  /// 小さなしぐさ（Phase 6-6。ふだんは止まっている）
  late final AnimationController _poseC = AnimationController(vsync: this);
  PetGesture _pose = PetGesture.tilt;
  double _poseDir = 1;

  /// しばらく出す表情（なでたときの反応）
  PetExpression? _moodX;
  Timer? _moodEnd;

  /// ふとした表情（いまの状態の顔と入れ替える。一時的な反応より弱い）
  PetExpression? _whimX;
  Timer? _whimEnd;

  /// いまの顔のもとになる気持ち
  PetExpression get _mind =>
      _whimX ??
      (!_smile && _merry(widget.expression)
          ? PetExpression.normal
          : widget.expression);

  void _whim(PetExpression x, Duration d) {
    if (!mounted || _asleep || _moodX != null || _happyBoost) return;
    // 絵も、近い気持ちの絵もないすがたでは、何もしない
    if (!_has(x) && !x.fallbacks.any(_has)) return;
    _whimEnd?.cancel();
    setState(() => _whimX = x);
    _whimEnd = Timer(d, _dropWhim);
  }

  void _dropWhim() {
    _whimEnd?.cancel();
    if (_whimX == null || !mounted) return;
    setState(() => _whimX = null);
  }

  /// 食べおわったあとの反応（ほかの反応が始まったら取りやめる）
  Timer? _eatEnd;
  final _particles = <_Particle>[];
  final _rand = math.Random();
  Timer? _ambient;
  bool _blink = false;

  /// ホームで、ふだんの顔が笑顔のとき、いま笑っているか（ときどき ふつうの顔にもどる。
  /// 固まった笑顔にしない。立っているときは、歩き・座りより ゆっくり変わる）
  bool _smile = true;
  bool _happyBoost = false;

  /// 大よろこびの光（[_fx] の進み具合で消える）
  bool _glow = false;
  double _tiltDir = 1;
  int _pendingJumps = 0;

  /// おひるね（自発的なふるまい。数秒で起きる。さわるとすぐ起きる）
  bool _napping = false;
  Timer? _napEnd;

  /// 見わたす（左 → 右）の 2 回目
  Timer? _lookNext;

  /// 寝ている絵にするか。よろこぶ・驚くなどの演出のあいだは、寝ていても起きた顔にする
  /// （ごほうび・進化の演出をじゃましない。Phase 4o）
  bool get _asleep =>
      widget.sleeping && _moodX == null && !_happyBoost || _napping;

  bool get _reduced => MediaQuery.of(context).disableAnimations;

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
    WidgetsBinding.instance.addObserver(this);
    _fx.addStatusListener((s) {
      if (s == AnimationStatus.completed) _glow = false;
    });
    _jumpC.addStatusListener((s) {
      if (s == AnimationStatus.completed && _pendingJumps > 0) {
        _pendingJumps--;
        _jumpC.forward(from: 0);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  /// 前のペットの表情・動き・記号を持ち越さない
  void _reset() {
    for (final t in [
      _moodEnd,
      _whimEnd,
      _eatEnd,
      _yawnEnd,
      _boostEnd,
      _napEnd,
      _lookNext,
    ]) {
      t?.cancel();
    }
    for (final c in [_jumpC, _fx, _tilt, _shake, _poseC]) {
      c.value = 0;
    }
    _particles.clear();
    _moodX = _whimX = null;
    _pendingJumps = 0;
    _happyBoost = _glow = _blink = _napping = false;
    _smile = true;
  }

  /// 変身した・もとにもどった（同じ子）：前のすがたの まばたき・ふとした表情・しぐさは終わらせる。
  /// 食べた・なでたなどの反応はこの子の気持ちなので続ける（絵は、新しいすがたの物になる）
  void _changedForm() {
    _whimEnd?.cancel();
    _whimX = null;
    _blink = false;
    _smile = true;
    _poseC.value = 0;
  }

  @override
  void didUpdateWidget(LivelyPet old) {
    super.didUpdateWidget(old);
    if (old.pet.id != widget.pet.id) {
      _reset();
    } else if (old.pet.form != widget.pet.form) {
      _changedForm();
    }
    // 状態が変わったら、前の状態のときの表情を残さない
    if (old.expression != widget.expression ||
        old.sleeping != widget.sleeping) {
      _whimEnd?.cancel();
      _whimX = null;
      _smile = true;
    }
    widget.controller?._state = this;
    if (old.sleeping != widget.sleeping) _syncMotion();
  }

  void _syncMotion() {
    // 見えていない間（ほかのタブ・上に重なった画面・広告・裏）は、タイマーも止める
    final life = WidgetsBinding.instance.lifecycleState;
    final running =
        !_reduced &&
        TickerMode.valuesOf(context).enabled &&
        (life == null ||
            life == AppLifecycleState.resumed ||
            life == AppLifecycleState.inactive);
    if (running) {
      if (!_idle.isAnimating) _idle.repeat();
      _ambient ??= Timer.periodic(const Duration(milliseconds: 2800), _tick);
    } else {
      _idle.stop();
      _ambient?.cancel();
      _ambient = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    _syncMotion();
  }

  /// ときどき：まばたき・首かしげ・その場で小さく跳ねる
  void _tick(Timer _) {
    if (!mounted || _asleep) return;
    final r = _rand.nextDouble();
    final p = widget.pet;
    final pose = _poseNow;
    if (widget.actor != null &&
        _posable &&
        _whimX == null &&
        _merry(widget.expression)) {
      // 笑った顔と、ふつうの顔を行き来する（2.8 秒より短くは変えない）。
      // 立っているとき：微笑みは平均 14 秒、ふつうの顔は平均 7 秒
      final turn = pose != null
          ? 0.5
          : _smile
          ? 0.2
          : 0.4;
      if (_rand.nextDouble() < turn) return setState(() => _smile = !_smile);
    }
    // まばたきは、ふつうの顔のときだけ（よろこび・眠そうな顔に開いた目の絵をはさまない）
    final closed = _closedFace;
    final blinks = pose == null
        ? _posable &&
              (closed == PetExpression.blink ? _plain : true) &&
              _has(closed)
        : pose.wearing(closed, _has) != null &&
              (closed != PetExpression.blink || _shown == pose.plain);
    // 座ってじっとしているときは、少し多め
    if (r < (pose == PetPose.sit ? 0.65 : 0.45) && blinks) {
      setState(() => _blink = true);
      // 眠いときは、まぶたが落ちるように、ゆっくり閉じる
      final slow = closed == PetExpression.sleep;
      Future.delayed(Duration(milliseconds: slow ? 900 : 140), () {
        if (mounted) setState(() => _blink = false);
      });
    } else if (widget.actor != null) {
      // ホーム：しぐさは HomeStage が性格に合わせて起こす
      return;
    } else if (r < 0.7) {
      _tiltDir = _rand.nextBool() ? 1 : -1;
      _tilt.forward(from: 0);
    } else if (r < 0.8 && p.stage != GrowthStage.egg) {
      _jumpC.forward(from: 0);
    }
  }

  void _jump({bool hearts = false}) {
    _wake();
    if (_reduced) {
      if (hearts) _emit('♥', 3, Colors.pinkAccent);
      return;
    }
    _jumpC.forward(from: 0);
    if (hearts) _emit('♥', 3, Colors.pinkAccent);
  }

  void _eat(VoidCallback then) {
    if (!_has(PetExpression.eat)) return then();
    _mood(PetExpression.eat, LivelyPetController.eatFor);
    _eatEnd = Timer(LivelyPetController.eatFor, () {
      if (mounted) then();
    });
  }

  /// あくび：大きく口をあけて → 目を閉じたまま（または ねむい顔で）セリフの終わりまで
  Timer? _yawnEnd;
  void _yawn(Duration d) {
    if (!_has(PetExpression.yawn)) return _mood(_drowsyFace, d);
    _mood(PetExpression.yawn, d);
    if (d <= _yawnFor) return;
    _yawnEnd = Timer(_yawnFor, () {
      if (mounted && _moodX != null) setState(() => _moodX = _drowsyFace);
    });
  }

  static const _yawnFor = Duration(milliseconds: 1900);

  /// 前の反応（困り顔など）を終わらせて、新しい反応に場所をゆずる
  void _clearMood() {
    _eatEnd?.cancel();
    _yawnEnd?.cancel();
    _moodEnd?.cancel();
    _whimEnd?.cancel();
    _moodX = _whimX = null;
  }

  void _settle() {
    if (!mounted) return;
    _lookNext?.cancel();
    _boostEnd?.cancel();
    if (_moodX == null && !_happyBoost && !_napping) return;
    _wake();
    setState(() {
      _clearMood();
      _happyBoost = false;
    });
  }

  void _celebrate([Duration? hold]) {
    _wake();
    setState(() {
      _clearMood();
      _happyBoost = true;
    });
    _boostFor(hold ?? const Duration(milliseconds: 2200));
    _emit('♥', 4, Colors.pinkAccent);
    _emit('✦', 4, const Color(0xFFFFC94D));
    if (_reduced) return;
    _pendingJumps = 1;
    _jumpC.forward(from: 0);
  }

  /// よろこび顔を [d] のあいだ続ける（続けて呼ばれたら延長。破棄時に止める）
  Timer? _boostEnd;
  void _boostFor(Duration d) {
    _boostEnd?.cancel();
    _boostEnd = Timer(d, () {
      if (mounted) setState(() => _happyBoost = false);
    });
  }

  void _cheer([Duration? hold]) {
    _wake();
    setState(() {
      _clearMood();
      _happyBoost = true;
      _glow = true;
    });
    _boostFor(hold ?? const Duration(milliseconds: 3200));
    _emit('♥', 5, Colors.pinkAccent);
    _emit('✦', 6, const Color(0xFFFFC94D));
    _emit('♪', 2, const Color(0xFF6FB7E9));
    if (_reduced) return;
    _pendingJumps = 1;
    _jumpC.forward(from: 0);
  }

  void _warmGlow() {
    if (_reduced) return;
    setState(() => _glow = true);
    _emit('♥', 2, const Color(0xFFFFB366));
    _tiltDir = 1;
    _tilt.forward(from: 0);
  }

  void _mood(PetExpression x, Duration d, {String? symbol}) {
    _wake();
    setState(() {
      _clearMood();
      _moodX = x;
      _happyBoost = false;
    });
    _moodEnd = Timer(d, () {
      if (mounted) setState(() => _moodX = null);
    });
    if (symbol != null) _emit(symbol, 2, const Color(0xFF6FA8DC));
  }

  void _react(PatReaction r, [Duration? hold]) {
    final d = hold ?? const Duration(milliseconds: 2400);
    final long = hold ?? const Duration(milliseconds: 3200);
    switch (r) {
      case PatReaction.wary:
        // すこし身を引く
        _mood(PetExpression.normal, d);
        _tiltDir = -1;
        if (!_reduced) _tilt.forward(from: 0);
        _emit('…', 1, const Color(0xFF8A8F99));
      case PatReaction.calm:
        _mood(PetExpression.normal, d);
        _emit('♪', 1, const Color(0xFF6FB7E9));
      case PatReaction.shy:
        _mood(PetExpression.shy, d);
        _emit('♡', 2, const Color(0xFFF48FB1));
        _emit('///', 1, const Color(0xFFE57373));
      case PatReaction.happy:
        _mood(PetExpression.happy, d);
        _jump(hearts: true);
      case PatReaction.delighted:
        _cheer();
        _mood(PetExpression.delighted, long);
      case PatReaction.reluctant:
        // 軽く嫌がる：困った顔で、すこし身を引く
        _mood(PetExpression.troubled, d);
        _tiltDir = 1;
        if (!_reduced) _tilt.forward(from: 0);
        _emit('💧', 1, const Color(0xFF6FA8DC));
      case PatReaction.troubled:
        _mood(PetExpression.troubled, d);
        _emit('💦', 2, const Color(0xFF6FA8DC));
        if (!_reduced) _shake.forward(from: 0);
      case PatReaction.angry:
        _mood(PetExpression.angry, long);
        _emit('💢', 2, const Color(0xFFE53935));
        if (!_reduced) _shake.forward(from: 0);
      case PatReaction.asleep:
        // まだ寝ている：すこし身じろぎするだけ（目は開けない）
        _emit('…', 1, const Color(0xFF7C8CC8));
        _tiltDir = _rand.nextBool() ? 1 : -1;
        if (!_reduced) _tilt.forward(from: 0);
      case PatReaction.drowsy:
        // ねむい顔の絵がなければ、目を閉じて あくび → いつもの顔（ぱっちりした目のままにしない）
        _has(PetExpression.sleepy)
            ? _mood(PetExpression.sleepy, long)
            : _yawn(const Duration(milliseconds: 1900));
        _emit('〜', 2, const Color(0xFF8A9BC8));
        _tiltDir = -1;
        if (!_reduced) _tilt.forward(from: 0);
      case PatReaction.crabby:
        _mood(PetExpression.troubled, long);
        _emit('💢', 1, const Color(0xFFE57373));
        if (!_reduced) _shake.forward(from: 0);
    }
  }

  /// ねむい顔。絵がなければ、閉じた目で代わりにする（それもなければ ふつう）
  PetExpression get _drowsyFace =>
      !_has(PetExpression.sleepy) && _has(PetExpression.sleep)
      ? PetExpression.sleep
      : PetExpression.sleepy;

  /// おひるねから起きる（なでた・ごはんなど、ユーザーの操作を優先）
  void _wake() {
    if (!_napping) return;
    _napEnd?.cancel();
    setState(() => _napping = false);
  }

  /// 自発的なふるまい（Phase 4g）。動きを減らす設定では、動かさずに記号だけ出す
  void _idleMotion(IdleMotion m, [Duration? hold]) {
    if (!mounted) return;
    switch (m) {
      case IdleMotion.none:
        break;
      case IdleMotion.yawn:
        // あくびの顔（なければ、ねむい顔・閉じた目）で、ゆっくり かたむく
        _yawn(hold ?? const Duration(milliseconds: 1600));
        _emit('〜', 1, const Color(0xFF8A9BC8));
        _tiltDir = -1;
        if (!_reduced) _tilt.forward(from: 0);
      case IdleMotion.nap:
        _nap(hold ?? const Duration(seconds: 6));
      case IdleMotion.lookAround:
        if (_reduced) {
          _emit('？', 1, const Color(0xFF8A8F99));
          return;
        }
        _tiltDir = -1;
        _tilt.forward(from: 0);
        _lookNext?.cancel();
        _lookNext = Timer(const Duration(milliseconds: 950), () {
          if (!mounted) return;
          _tiltDir = 1;
          _tilt.forward(from: 0);
        });
      case IdleMotion.hearts:
        _emit('♥', 2, Colors.pinkAccent);
      case IdleMotion.notes:
        _emit('♪', 2, const Color(0xFF6FB7E9));
      case IdleMotion.hop:
        _jump();
      case IdleMotion.cheer:
        _celebrate(hold);
    }
  }

  void _nap(Duration d) {
    if (!mounted) return;
    _wake();
    _dropWhim();
    setState(() => _napping = true);
    _napEnd?.cancel();
    _napEnd = Timer(d, () {
      if (mounted) setState(() => _napping = false);
    });
  }

  void _gesture(PetGesture g) {
    if (!mounted || _reduced || _asleep) return;
    // 困った顔のまま、はねない
    if ((g == PetGesture.hop || g == PetGesture.sway) &&
        _whimX != null &&
        !_merry(_whimX!)) {
      _dropWhim();
    }
    _pose = g;
    _poseDir = _rand.nextBool() ? 1 : -1;
    _poseC
      ..duration = Duration(milliseconds: g.ms)
      ..forward(from: 0);
  }

  /// ふつうの顔の絵を出しているか（おなかすいた顔などの絵がなく、ふつうの絵で代わりに
  /// 出しているときも同じ）。まばたきは、このときだけ
  bool get _plain {
    if (_asleep || _moodX != null || _happyBoost) return false;
    final x = _mind;
    return x == PetExpression.normal ||
        !_has(x) && !x.fallbacks.any(_has) && _has(PetExpression.normal);
  }

  /// いまの状態の顔のまま、目を閉じた顔（まばたき・うとうと）。
  /// 眠い顔・困り顔のときに、ふつうの顔のまばたきをはさまない
  PetExpression get _closedFace {
    final x = _mind;
    if (x == PetExpression.sleepy && _has(PetExpression.sleepy)) {
      return PetExpression.sleep;
    }
    if (x == PetExpression.sulky && _has(PetExpression.sulkyblink)) {
      return PetExpression.sulkyblink;
    }
    final worried =
        x == PetExpression.troubled ||
        !_has(x) && x.fallbacks.contains(PetExpression.troubled);
    return worried && _has(PetExpression.troubled)
        ? PetExpression.troubledblink
        : PetExpression.blink;
  }

  /// まばたきの絵。目を閉じている間（[_blink]）に顔が変わって、ふつうの顔のまばたきしか
  /// 残っていないときは null（いまの顔のまま。すねた子に、笑った口のまばたきをはさまない）
  PetExpression? _blinkFace(PetPose? pose) {
    if (!_blink) return null;
    final x = _closedFace;
    if (x != PetExpression.blink) return x;
    final open = pose == null
        ? _plain
        : (pose.wearing(_mind, _has) ?? pose.plain) == pose.plain;
    return open ? x : null;
  }

  /// 歩き・座りの絵を使ってよいか。一時的な表情（なでた・食べた・あくび）や、眠っている間は使わない。
  /// いまの状態の顔（ごきげん・満腹の笑顔など）のときは使う：笑った立ち絵のまま横へすべらせない
  bool get _posable => !_asleep && _moodX == null && !_happyBoost;

  static bool _merry(PetExpression x) => FaceWhims.isMerry(x);

  /// 変身中の困り顔・不満顔・眠い顔など：その形（歩き・座り）に合う顔の絵がなければ、立ち絵で気持ちを出す
  /// （狼男・妖精の歩きは顔の向きがちがい、笑った顔の絵しかない。すねているのに、笑って歩かせない。Ver.2.1）
  bool _wears(PetPose pose) {
    if (widget.pet.form == 'normal') return true;
    final x = _mind;
    return x == PetExpression.normal ||
        _merry(x) ||
        pose.wearing(x, _has) != null;
  }

  /// いまの体の形（歩き・座り）。その絵がない・立っているときは null
  PetPose? get _poseNow {
    final a = widget.actor;
    if (a == null || widget.pet.stage == GrowthStage.egg) return null;
    final temporary = !_posable;
    if (a.sitting >= 0.5) {
      // 操作があって立ち上がるとちゅうは、もう立った絵で反応する
      return _has(PetExpression.sit) &&
              (temporary ? a.resting : _wears(PetPose.sit))
          ? PetPose.sit
          : null;
    }
    // 操作があって止まる瞬間は、もう正面の絵で反応する
    if (temporary && !a.walking) return null;
    if (!a.stepping ||
        !_has(PetExpression.walk) ||
        !_has(PetExpression.walk2)) {
      return null;
    }
    if (!temporary && !_wears(PetPose.walk)) return null;
    return a.otherFoot ? PetPose.walk2 : PetPose.walk;
  }

  /// いま出す絵。体の形と、顔の気持ちから 1 枚を選ぶ。
  /// 合う絵がなければ、状態の顔は「その形のふつうの顔」、一時的な顔は「正面の、その顔」で出す
  PetExpression get _shown {
    final pose = _poseNow;
    if (pose == null) return _expression;
    if (!_posable) return pose.wearing(_expression, _has) ?? _expression;
    final state = _mind;
    final face =
        _blinkFace(pose) ??
        // 走りまわっている間は、楽しそうに（ふとした困り顔のまま走らない）
        (widget.actor!.running &&
                (widget.expression == PetExpression.normal ||
                    _merry(widget.expression))
            ? PetExpression.happy
            : state);
    // 目を閉じた絵がない形（眠い顔で歩くなど）では、いまの顔のまま
    return pose.wearing(face, _has) ?? pose.wearing(state, _has) ?? pose.plain;
  }

  /// このすがたに、その絵があるか（毎コマ調べるので、覚えておく。build のたびに作り直す）
  final _known = <PetExpression, bool>{};
  bool _has(PetExpression x) => _known[x] ??= _find(x);

  bool _find(PetExpression x) {
    final catalog = ref.read(petAssetCatalogProvider).valueOrNull;
    final p = widget.pet;
    return catalog?.has(p.speciesId, p.stage, p.branch, x, form: p.form) ??
        false;
  }

  void _emit(String symbol, int n, Color color) {
    final now = _fx.lastElapsedDuration ?? Duration.zero;
    setState(() {
      _particles.removeWhere((_) => !_fx.isAnimating);
      for (var i = 0; i < n; i++) {
        _particles.add(
          _Particle(symbol, (_rand.nextDouble() - 0.5) * 1.4, color, now),
        );
      }
    });
    _fx.forward(from: 0);
  }

  @override
  void dispose() {
    // ペットを切り替えると、新しいペットが先につながってから古いほうが消える。
    // 自分がつながっているときだけ外す（新しいペットの操作を消さない）
    if (widget.controller?._state == this) widget.controller?._state = null;
    WidgetsBinding.instance.removeObserver(this);
    _ambient?.cancel();
    _boostEnd?.cancel();
    _moodEnd?.cancel();
    _whimEnd?.cancel();
    _eatEnd?.cancel();
    _yawnEnd?.cancel();
    _napEnd?.cancel();
    _lookNext?.cancel();
    _shake.dispose();
    _idle.dispose();
    _jumpC.dispose();
    _fx.dispose();
    _tilt.dispose();
    _poseC.dispose();
    super.dispose();
  }

  PetExpression get _expression {
    // 閉じた目の絵がなければ、PetSprite が normal で代わりに出す
    if (_asleep) return PetExpression.sleep;
    if (_moodX != null) return _moodX!;
    if (_happyBoost) return PetExpression.happy;
    final closed = _blinkFace(null);
    return closed != null && _has(closed) ? closed : _mind;
  }

  /// 先読みしたすがた（同じすがたでは、くり返さない）
  String? _warmed;

  /// このすがたの表情の画像を、先に読んでおく。初めての表情に切り替わる瞬間に、
  /// 画像の読みこみで絵が一瞬消えるのを防ぐ（Phase 5。1 枚 30KB ほど）
  void _warm(PetAssetCatalog catalog) {
    final p = widget.pet;
    final key = '${p.speciesId}/${p.stage}/${p.branch}/${p.form}';
    if (key == _warmed) return;
    _warmed = key;
    final paths = {
      for (final x in PetExpression.values)
        (p.form != 'normal'
                ? catalog.resolveForm(p.form, x)
                : catalog.resolve(p.speciesId, p.stage, p.branch, x))
            .path,
    }.whereType<String>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final path in paths) {
        precacheImage(AssetImage(path), context, onError: (_, _) {});
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(petAssetCatalogProvider).valueOrNull;
    _known.clear();
    if (catalog != null) _warm(catalog);
    final p = widget.pet;
    final style = DreamForm.idleOf(p.speciesId, p.form);
    final size = widget.size;
    // 同じ絵は、同じ部品を使いまわす（毎コマ作り直さない）
    final made = <PetExpression, PetSprite>{};
    PetSprite art(PetExpression x) => made[x] ??= PetSprite(
      speciesId: p.speciesId,
      stage: p.stage,
      branch: p.branch,
      expression: x,
      form: p.form,
      size: size,
      animate: true,
    );
    void tap() {
      _wake();
      if (widget.tapHearts) _jump(hearts: true);
      widget.onTap?.call();
    }

    final actor = widget.actor;
    final moving = _animated(p, style, size, art, actor);
    if (actor == null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: SizedBox(width: size * 1.2, height: size * 1.25, child: moving),
      );
    }
    return SizedBox(
      width: size * 1.2,
      height: size * 1.25,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.bottomCenter,
        children: [
          // 毎コマ動く絵は、読み上げの対象にしない（コマごとに知らせが出るのを防ぐ）
          Positioned.fill(child: ExcludeSemantics(child: moving)),
          // さわれるのは体のあたりだけ（まわりの地面は、呼びよせるタップに使う）
          Positioned(
            bottom: 0,
            width: size * 0.86,
            height: size,
            child: Semantics(
              label: '${p.name}を なでる',
              button: true,
              child: GestureDetector(
                key: const Key('pet-body'),
                behavior: HitTestBehavior.opaque,
                onTap: tap,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _animated(
    PetGrowth p,
    IdleStyle style,
    double size,
    Widget Function(PetExpression) art,
    HomeActor? actor,
  ) => AnimatedBuilder(
    animation: Listenable.merge([
      _idle,
      _jumpC,
      _fx,
      _tilt,
      _shake,
      _poseC,
      ?actor,
    ]),
    builder: (context, _) {
      final t = _idle.value * 2 * math.pi;
      final slow = _asleep ? 0.4 : 1.0;
      // 待機の動き（種族ごと）
      var dy = 0.0, dx = 0.0, rot = 0.0;
      switch (style) {
        case IdleStyle.hop:
          dy = -math.max(0, math.sin(t * 2)) * 6 * slow;
        case IdleStyle.waddle:
          rot = math.sin(t * 2) * 0.05 * slow;
        case IdleStyle.sway:
          rot = math.sin(t) * 0.06 * slow;
        case IdleStyle.float:
          dy = math.sin(t) * 8 * slow - 6;
        case IdleStyle.roll:
          dx = math.sin(t) * 6 * slow;
          rot = math.sin(t) * 0.04 * slow;
      }
      if (p.stage == GrowthStage.egg) {
        // たまご：ときどきゆれる
        dy = 0;
        rot = math.sin(t * 3) * 0.04 * math.max(0, math.sin(t));
      }
      final breathe = 1 + math.sin(t * (_asleep ? 1 : 2)) * 0.015;
      var flip = 1.0;
      final walk = actor?.pose(
        style,
        size,
        drawn:
            _has(PetExpression.walk) &&
            _has(PetExpression.walk2) &&
            (!_posable || _wears(PetPose.walk)),
      );
      // 体の形（座る・歩く・立つ）と顔から、出す絵を 1 枚に決める
      final seated = _poseNow == PetPose.sit;
      final picture = art(_shown);
      if (actor != null && p.stage != GrowthStage.egg) {
        // 歩きまわるとき：立ち止まっている間は、呼吸と小さな揺れだけ
        // （はずむ種族も地面から浮かせない）
        final still = 1 - actor.gait;
        if (style == IdleStyle.hop) dy = 0;
        dx *= still;
        rot *= 0.6 * still;
      }
      // ジャンプ：最初につぶれ、上がって、着地でつぶれる
      final j = _jumpC.value;
      var sx = 1.0, sy = breathe;
      if (_jumpC.isAnimating) {
        final h = math.sin(math.pi * j);
        dy -= h * size * 0.16;
        if (j < 0.15) {
          final q = j / 0.15;
          sx = 1 + 0.1 * q;
          sy = 1 - 0.1 * q;
        } else if (j > 0.85) {
          final q = (j - 0.85) / 0.15;
          sx = 1 + 0.12 * math.sin(math.pi * q);
          sy = 1 - 0.12 * math.sin(math.pi * q);
        } else {
          sx = 0.95;
          sy = 1.06;
        }
      }
      rot += _tiltDir * 0.09 * math.sin(math.pi * _tilt.value);
      if (actor != null && walk != null) {
        final g = _poseC.isAnimating && !_asleep
            ? gesturePose(_pose, _poseC.value, _poseDir)
            : gesturePose(_pose, 0, 1);
        dx += g.dx * size;
        dy += g.dy * size + walk.dy;
        rot += g.rot + walk.rot;
        sx *= g.sx * walk.sx;
        sy *= g.sy * walk.sy;
        // 向きを変える：少し細くなったところで左右を返す（紙のように薄く見せない）
        final f = actor.facing * g.face;
        flip = (f < 0 ? -1 : 1) * (0.72 + 0.28 * f.abs());
        // 座った絵を出せないのに座りつづけている間は、立った絵をつぶさない
        // （立ち上がるとちゅうの伸び縮みだけ使う）
        if (seated ||
            _posable && _has(PetExpression.sit) && _wears(PetPose.sit) ||
            !actor.resting) {
          final s = actor.sitPose(
            seated: seated,
            tall: p.form != 'normal' && _has(PetExpression.sit),
          );
          sx *= s.sx;
          sy *= s.sy;
        }
      }
      // 影の小ささ（ジャンプ・足ぶみで体が浮いた分）
      final air = (-dy / (size * 0.16)).clamp(0.0, 1.0);
      if (_shake.isAnimating) {
        dx += math.sin(_shake.value * math.pi * 6) * 7 * (1 - _shake.value);
      }
      return Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.bottomCenter,
        children: [
          // 大よろこびの光（うしろでふわっと広がって消える）
          if (_glow && _fx.isAnimating)
            Positioned(
              bottom: size * 0.05,
              child: Opacity(
                opacity: (1 - _fx.value).clamp(0.0, 1.0) * 0.85,
                child: Container(
                  width: size * (0.9 + 0.3 * _fx.value),
                  height: size * (0.9 + 0.3 * _fx.value),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [Color(0xCCFFF3B0), Color(0x00FFF3B0)],
                    ),
                  ),
                ),
              ),
            ),
          // 影（ジャンプで小さくなる）
          Positioned(
            bottom: size * 0.08,
            child: Container(
              width: size * (seated ? 0.6 : 0.55) * (1 - 0.3 * air),
              height: size * 0.07,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(size),
              ),
            ),
          ),
          Positioned(
            bottom: size * 0.0,
            child: Transform.translate(
              offset: Offset(dx, dy),
              child: Transform(
                // 足もと（下から 12%）を軸にする：伸び縮み・かたむきで足がずれない
                alignment: const Alignment(0, 0.765),
                transform: Matrix4.identity()
                  ..rotateZ(rot)
                  ..scaleByDouble(sx * flip, sy, 1, 1),
                child: picture,
              ),
            ),
          ),
          if (_asleep) _zzz(size, t),
          ..._particleWidgets(size),
        ],
      );
    },
  );

  Widget _zzz(double size, double t) {
    final phase = (_idle.value * 2) % 1;
    return Positioned(
      top: size * 0.12 - phase * 20,
      right: size * 0.12,
      child: Opacity(
        opacity: _reduced ? 1 : (1 - phase).clamp(0.0, 1.0),
        child: Text(
          'Z z',
          style: TextStyle(
            fontSize: size * 0.11,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF7C8CC8),
          ),
        ),
      ),
    );
  }

  List<Widget> _particleWidgets(double size) {
    // 動きを減らす設定では、浮かび上がらずにその場で消える（フェードだけ）
    if (!_fx.isAnimating) return const [];
    final v = _fx.value;
    final rise = _reduced ? 0.0 : v;
    return [
      for (final (i, pt) in _particles.indexed)
        Positioned(
          bottom: size * (0.55 + rise * 0.55 + (i % 3) * 0.05),
          left: size * (0.6 + pt.dx * 0.5),
          child: Opacity(
            opacity: (1 - v).clamp(0.0, 1.0),
            child: Text(
              pt.symbol,
              style: TextStyle(
                fontSize: size * (0.1 + (i % 2) * 0.03),
                color: pt.color,
              ),
            ),
          ),
        ),
    ];
  }
}
