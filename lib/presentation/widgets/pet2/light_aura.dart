import 'dart:math' as math;

import 'package:flutter/material.dart';

/// ひかりの演出（Phase 5）。専用の画像がない「ひかり」の段階で、おとなの画像に重ねる。
///
/// うしろの光・まわりの粒だけで、画像そのものは変えない（位置・大きさもそのまま）。
/// [animate] が false・OS の「アニメーションを減らす」では、止まった光だけを出す
class LightAura extends StatefulWidget {
  const LightAura({
    super.key,
    required this.size,
    required this.child,
    this.animate = false,
  });

  final double size;
  final Widget child;
  final bool animate;

  @override
  State<LightAura> createState() => _LightAuraState();
}

class _LightAuraState extends State<LightAura>
    with SingleTickerProviderStateMixin {
  // 止まっているときも見える明るさから始める
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
    value: 0.25,
  );

  void _sync() {
    if (widget.animate && !MediaQuery.of(context).disableAnimations) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(LightAura old) {
    super.didUpdateWidget(old);
    if (old.animate != widget.animate) _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size.square(widget.size),
      painter: _AuraPainter(_c, back: true),
      foregroundPainter: _AuraPainter(_c, back: false),
      child: widget.child,
    ),
  );
}

class _AuraPainter extends CustomPainter {
  _AuraPainter(this.t, {required this.back}) : super(repaint: t);
  final Animation<double> t;

  /// うしろの光か（false：手前の粒）
  final bool back;

  @override
  void paint(Canvas canvas, Size s) {
    final a = t.value * 2 * math.pi;
    final center = Offset(s.width / 2, s.height * 0.52);
    if (back) {
      final r = s.width * (0.50 + 0.03 * math.sin(a));
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Color.fromRGBO(255, 240, 160, 0.85 + 0.1 * math.sin(a)),
              const Color(0x66FFE680),
              const Color(0x00FFE680),
            ],
            stops: const [0, 0.62, 1],
          ).createShader(Rect.fromCircle(center: center, radius: r)),
      );
      return;
    }
    for (var i = 0; i < 6; i++) {
      final angle = i * math.pi / 3 + 0.4;
      final on = 0.5 + 0.5 * math.sin(a + i * 1.7);
      final p =
          center +
          Offset(math.cos(angle) * s.width, math.sin(angle) * s.height) * 0.43;
      final r = s.width * (0.014 + 0.022 * on);
      canvas.drawPath(
        Path()
          ..moveTo(p.dx, p.dy - r)
          ..quadraticBezierTo(p.dx, p.dy, p.dx + r, p.dy)
          ..quadraticBezierTo(p.dx, p.dy, p.dx, p.dy + r)
          ..quadraticBezierTo(p.dx, p.dy, p.dx - r, p.dy)
          ..quadraticBezierTo(p.dx, p.dy, p.dx, p.dy - r)
          ..close(),
        Paint()..color = Color.fromRGBO(255, 214, 79, 0.35 + 0.65 * on),
      );
    }
  }

  @override
  bool shouldRepaint(_AuraPainter old) => old.back != back;
}
