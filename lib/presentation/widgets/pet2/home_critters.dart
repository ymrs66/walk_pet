import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../domain/pets/home_life.dart';

/// 背景に来た生き物・落ち葉 1 回分（Phase 6-6b）。
///
/// 道すじは、来たときに決まる（[at] は時間だけで決まる）ので、ペットが先回りして追いかけられる。
/// 横は −1（左の端）〜1（右の端）、高さはペットの大きさを 1 とした地面からの高さ。
class CritterFlight {
  CritterFlight(this.kind, math.Random r, {this.leafColor = 0xFFA9CF5A})
    : side = r.nextBool() ? 1 : -1,
      seed = r.nextDouble() * 10,
      tint = r.nextInt(_wings.length),
      count = switch (kind) {
        Critter.leaf => 1 + r.nextInt(3),
        Critter.firefly => 3 + r.nextInt(3),
        _ => 1,
      };

  final Critter kind;

  /// どちらから来るか
  final double side;
  final double seed;
  final int tint;
  final int count;
  final int leafColor;

  /// 来てからの秒数
  double t = 0;

  double get seconds => switch (kind) {
    Critter.butterfly => 15,
    Critter.leaf => 9,
    Critter.firefly => 14,
    Critter.shootingStar => 1,
  };

  bool get done => t >= seconds;

  static const _wings = [
    Color(0xFFFFFFFF),
    Color(0xFFFFE27A),
    Color(0xFFFFB9C6),
    Color(0xFFAEDCFF),
  ];

  /// [time] 秒のときの [i] 匹目（枚目）の場所
  Offset at(double time, [int i = 0]) {
    final s = seed + i * 2.3;
    switch (kind) {
      case Critter.butterfly:
        // 横切りながら、ふわふわ寄り道する
        final v = (time / seconds).clamp(0.0, 1.0);
        final x = side * (1.25 - 2.5 * v) + 0.34 * math.sin(v * 9 + s);
        final y = 0.72 + 0.2 * math.sin(v * 13 + s) + 0.04 * math.sin(time * 6);
        return Offset(x, y);
      case Critter.leaf:
        // 少しずつずれて落ちて、地面でしばらく休む
        final local = math.max(0.0, time - i * 1.3);
        final v = (local / 5.2).clamp(0.0, 1.0);
        final x =
            side * (0.75 - 0.5 * i) -
            side * 0.45 * v +
            0.13 * math.sin(v * 8 + s) * (1 - v);
        return Offset(x, 1.15 * (1 - v) + 0.02 * i);
      case Critter.firefly:
        final x = 0.85 * math.sin(time * 0.22 + s) * (i.isEven ? 1 : -1);
        final y = 0.45 + 0.3 * math.sin(time * 0.35 + s * 1.7);
        return Offset(x, y);
      case Critter.shootingStar:
        return Offset(side * 0.5, 1);
    }
  }

  /// 現れるとき・消えるときの濃さ
  double fade([int i = 0]) {
    final out = ((seconds - t) / 1.2).clamp(0.0, 1.0);
    final start = kind == Critter.leaf ? i * 1.3 : 0.0;
    return math.min(((t - start) / 0.8).clamp(0.0, 1.0), out);
  }
}

/// 生き物と、地面をタップしたときの印を描く（ペットの手前）
class CritterPainter extends CustomPainter {
  CritterPainter({
    required super.repaint,
    required this.flight,
    required this.mark,
    required this.petSize,
    required this.feet,
  });

  final CritterFlight? Function() flight;

  /// タップした場所と、進み具合（0〜1）
  final (Offset, double)? Function() mark;
  final double petSize;

  /// 地面の高さ（上から）
  final double feet;

  static const _line = Color(0xFF8A6548);

  @override
  void paint(Canvas canvas, Size size) {
    if (mark() case (final at, final v)) {
      canvas.drawOval(
        Rect.fromCenter(
          center: at,
          width: petSize * (0.12 + 0.2 * v),
          height: petSize * (0.05 + 0.08 * v),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = Colors.white.withValues(alpha: 0.9 * (1 - v)),
      );
    }
    final f = flight();
    if (f == null) return;
    for (var i = 0; i < f.count; i++) {
      final p = f.at(f.t, i);
      final at = Offset(
        size.width / 2 + p.dx * size.width / 2,
        feet - p.dy * petSize,
      );
      // 上の端（吹き出し・歩数の欄）に近いところでは見えなくする
      final a = f.fade(i) * ((at.dy - 8) / 24).clamp(0.0, 1.0);
      if (a <= 0) continue;
      switch (f.kind) {
        case Critter.butterfly:
          _butterfly(canvas, at, f, a);
        case Critter.leaf:
          _leaf(canvas, at, f, i, a);
        case Critter.firefly:
          _firefly(canvas, at, f, i, a);
        case Critter.shootingStar:
          break; // 空の層（HomeSky）が描く
      }
    }
  }

  void _butterfly(Canvas c, Offset at, CritterFlight f, double a) {
    final s = petSize * 0.062;
    final open = 0.3 + 0.7 * math.sin(f.t * 11).abs();
    final wing = Paint()
      ..color = CritterFlight._wings[f.tint].withValues(alpha: a);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = _line.withValues(alpha: 0.75 * a);
    c
      ..save()
      ..translate(at.dx, at.dy)
      ..rotate(0.25 * math.sin(f.t * 1.7));
    for (final d in const [-1.0, 1.0]) {
      for (final r in [
        Rect.fromCenter(
          center: Offset(d * s * 0.62 * open, -s * 0.35),
          width: s * 1.15 * open,
          height: s * 1.2,
        ),
        Rect.fromCenter(
          center: Offset(d * s * 0.5 * open, s * 0.42),
          width: s * 0.85 * open,
          height: s * 0.8,
        ),
      ]) {
        c
          ..drawOval(r, wing)
          ..drawOval(r, edge);
      }
    }
    c
      ..drawLine(
        Offset(0, -s * 0.6),
        Offset(0, s * 0.6),
        Paint()
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..color = _line.withValues(alpha: a),
      )
      ..restore();
  }

  void _leaf(Canvas c, Offset at, CritterFlight f, int i, double a) {
    final s = petSize * 0.05;
    final path = Path()
      ..moveTo(-s, 0)
      ..quadraticBezierTo(0, -s * 0.95, s, 0)
      ..quadraticBezierTo(0, s * 0.95, -s, 0);
    final falling = f.at(f.t, i).dy > 0.03 + 0.02 * i;
    c
      ..save()
      ..translate(at.dx, at.dy)
      ..rotate(f.seed + i + (falling ? math.sin(f.t * 2.1 + i) * 0.9 : 0))
      ..drawPath(path, Paint()..color = Color(f.leafColor).withValues(alpha: a))
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = _line.withValues(alpha: 0.6 * a),
      )
      ..drawLine(
        Offset(-s * 1.25, 0),
        Offset(s * 0.5, 0),
        Paint()
          ..strokeWidth = 1.1
          ..color = _line.withValues(alpha: 0.6 * a),
      )
      ..restore();
  }

  void _firefly(Canvas c, Offset at, CritterFlight f, int i, double a) {
    final glow = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(f.t * 1.9 + i * 1.7));
    final s = petSize * 0.02;
    for (final (r, o) in const [(3.6, 0.12), (2.1, 0.28), (1.0, 1.0)]) {
      c.drawCircle(
        at,
        s * r,
        Paint()
          ..color = const Color(0xFFF6FF9E).withValues(alpha: o * glow * a),
      );
    }
  }

  @override
  bool shouldRepaint(CritterPainter old) =>
      old.petSize != petSize || old.feet != feet;
}
