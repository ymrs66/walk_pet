import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/pets/growth.dart';
import '../../../domain/pets/pet_assets.dart';
import '../../../domain/pets/species.dart';
import 'pet_sprite.dart';

/// 動くペット（Phase 2a）。画像がなくても Flutter の動きと記号で表情を出す。
///
/// - 待機：呼吸・種族ごとの動きの癖（[IdleStyle]）・ときどき首をかしげる
/// - タップ：ジャンプ（つぶれ・伸び）＋ハート
/// - ごはん：喜びのジャンプ 2 回＋ハート・光
/// - まばたき・ねむり：その表情の画像があるときだけ差し替える。ねむりは「Zz」の記号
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
  });

  final PetGrowth pet;
  final PetExpression expression;
  final double size;
  final bool sleeping;
  final VoidCallback? onTap;
  final LivelyPetController? controller;

  @override
  ConsumerState<LivelyPet> createState() => _LivelyPetState();
}

/// 外から動きを起こす（ごはん・進化の後など）
class LivelyPetController {
  _LivelyPetState? _state;
  void celebrate() => _state?._celebrate();

  /// ごほうび（食材・おみやげ）をもらったときの大よろこび：
  /// うれしい顔を長めに・2 回ジャンプ・ハートとキラキラを多め・うしろが光る
  void cheer() => _state?._cheer();
  void hop() => _state?._jump(hearts: true);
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
  final _particles = <_Particle>[];
  final _rand = math.Random();
  Timer? _ambient;
  bool _blink = false;
  bool _happyBoost = false;

  /// 大よろこびの光（[_fx] の進み具合で消える）
  bool _glow = false;
  double _tiltDir = 1;
  int _pendingJumps = 0;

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

  @override
  void didUpdateWidget(LivelyPet old) {
    super.didUpdateWidget(old);
    widget.controller?._state = this;
    if (old.sleeping != widget.sleeping) _syncMotion();
  }

  void _syncMotion() {
    final running =
        !_reduced &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused;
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
    if (!mounted || widget.sleeping) return;
    final r = _rand.nextDouble();
    final catalog = ref.read(petAssetCatalogProvider).valueOrNull;
    final p = widget.pet;
    if (r < 0.45 &&
        catalog != null &&
        catalog.has(p.speciesId, p.stage, p.branch, PetExpression.blink)) {
      setState(() => _blink = true);
      Future.delayed(const Duration(milliseconds: 140), () {
        if (mounted) setState(() => _blink = false);
      });
    } else if (r < 0.7) {
      _tiltDir = _rand.nextBool() ? 1 : -1;
      _tilt.forward(from: 0);
    } else if (r < 0.8 && p.stage != GrowthStage.egg) {
      _jumpC.forward(from: 0);
    }
  }

  void _jump({bool hearts = false}) {
    if (_reduced) {
      if (hearts) _emit('♥', 3, Colors.pinkAccent);
      return;
    }
    _jumpC.forward(from: 0);
    if (hearts) _emit('♥', 3, Colors.pinkAccent);
  }

  void _celebrate() {
    setState(() => _happyBoost = true);
    _boostFor(const Duration(milliseconds: 2200));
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

  void _cheer() {
    setState(() {
      _happyBoost = true;
      _glow = true;
    });
    _boostFor(const Duration(milliseconds: 3200));
    _emit('♥', 5, Colors.pinkAccent);
    _emit('✦', 6, const Color(0xFFFFC94D));
    _emit('♪', 2, const Color(0xFF6FB7E9));
    if (_reduced) return;
    _pendingJumps = 1;
    _jumpC.forward(from: 0);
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
    widget.controller?._state = null;
    WidgetsBinding.instance.removeObserver(this);
    _ambient?.cancel();
    _boostEnd?.cancel();
    _idle.dispose();
    _jumpC.dispose();
    _fx.dispose();
    _tilt.dispose();
    super.dispose();
  }

  PetExpression get _expression {
    final catalog = ref.read(petAssetCatalogProvider).valueOrNull;
    final p = widget.pet;
    bool has(PetExpression x) =>
        catalog?.has(p.speciesId, p.stage, p.branch, x) ?? false;
    if (widget.sleeping && has(PetExpression.sleep)) return PetExpression.sleep;
    if (_blink) return PetExpression.blink;
    if (_happyBoost) return PetExpression.happy;
    return widget.expression;
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(petAssetCatalogProvider);
    final p = widget.pet;
    final style = SpeciesCatalog.byId(p.speciesId).idle;
    final size = widget.size;
    final sprite = PetSprite(
      speciesId: p.speciesId,
      stage: p.stage,
      branch: p.branch,
      expression: _expression,
      form: p.form,
      size: size,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        _jump(hearts: true);
        widget.onTap?.call();
      },
      child: SizedBox(
        width: size * 1.2,
        height: size * 1.25,
        child: AnimatedBuilder(
          animation: Listenable.merge([_idle, _jumpC, _fx, _tilt]),
          builder: (context, _) {
            final t = _idle.value * 2 * math.pi;
            final slow = widget.sleeping ? 0.4 : 1.0;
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
            final breathe = 1 + math.sin(t * (widget.sleeping ? 1 : 2)) * 0.015;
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
                    width: size * 0.55 * (1 - 0.3 * math.sin(math.pi * j)),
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
                      alignment: Alignment.bottomCenter,
                      transform: Matrix4.identity()
                        ..rotateZ(rot)
                        ..scaleByDouble(sx, sy, 1, 1),
                      child: sprite,
                    ),
                  ),
                ),
                if (widget.sleeping) _zzz(size, t),
                ..._particleWidgets(size),
              ],
            );
          },
        ),
      ),
    );
  }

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
