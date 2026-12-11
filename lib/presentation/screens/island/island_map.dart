import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../domain/island/island.dart';

/// 島のマップ（Phase 3 簡易版）。3 つの層に分ける：
/// 1. [IslandBasePainter]：海・島・**開いたエリアだけ**の景色（仮の図形）。
///    正式なマップ画像ができたら、この層だけを画像に替える（霧・名前・住人はそのまま）。
/// 2. [IslandFogPainter]：まだ開いていないエリアを覆う霧（別の層。マップ画像に描き込まない）。
/// 3. 名前・「？」・住人（ウィジェット。`island_screen.dart`）。
///
/// 位置は 0〜1（幅・高さに対する割合）。エリアの大きさは幅に対する割合。
class IslandBasePainter extends CustomPainter {
  IslandBasePainter({required this.unlocked});
  final Set<String> unlocked;

  @override
  void paint(Canvas canvas, Size s) {
    // 海
    canvas.drawRect(
      Offset.zero & s,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFBFE6F5), Color(0xFF9AD3EC)],
        ).createShader(Offset.zero & s),
    );
    // 島の形（すべてのエリアを包む。まだのエリアも土地はある＝霧で覆う）
    final land = Path();
    for (final a in IslandCatalog.areas) {
      land.addOval(_oval(a, s, 1.45));
    }
    canvas.drawPath(
      land.shift(const Offset(0, 6)),
      Paint()..color = const Color(0x33000000),
    );
    canvas.drawPath(land, Paint()..color = const Color(0xFFF3E6C4)); // 砂浜
    final inner = Path();
    for (final a in IslandCatalog.areas) {
      inner.addOval(_oval(a, s, 1.25));
    }
    canvas.drawPath(inner, Paint()..color = const Color(0xFFDCEBC0));
    // 開いたエリアの景色
    for (final a in IslandCatalog.areas) {
      if (!unlocked.contains(a.id)) continue;
      final o = _oval(a, s, 1);
      canvas.drawOval(o, Paint()..color = a.color);
      _decorate(canvas, a, o);
    }
  }

  static Rect _oval(IslandArea a, Size s, double k) => Rect.fromCenter(
    center: Offset(a.center.dx * s.width, a.center.dy * s.height),
    width: a.radius * s.width * 2 * k,
    height: a.radius * s.width * 1.6 * k,
  );

  /// エリアごとの簡単な飾り（仮）
  void _decorate(Canvas c, IslandArea a, Rect o) {
    final r = math.Random(a.id.hashCode);
    Offset at() => Offset(
      o.left + o.width * (0.2 + r.nextDouble() * 0.6),
      o.top + o.height * (0.2 + r.nextDouble() * 0.6),
    );
    final u = o.width / 20;
    switch (a.id) {
      case 'meadow':
        for (var i = 0; i < 7; i++) {
          c.drawCircle(
            at(),
            u * 0.5,
            Paint()..color = i.isEven ? Colors.white : const Color(0xFFFFD36E),
          );
        }
      case 'forest':
        for (var i = 0; i < 6; i++) {
          final p = at();
          c.drawCircle(p, u * 1.6, Paint()..color = const Color(0xFF3E8A55));
          if (i.isEven) {
            c.drawCircle(
              p + Offset(u * 1.4, u),
              u * 0.6,
              Paint()..color = const Color(0xFFE8705A),
            );
          }
        }
      case 'river':
        final w = Path()..moveTo(o.left + u, o.center.dy);
        for (var i = 1; i <= 6; i++) {
          w.relativeQuadraticBezierTo(
            o.width / 12,
            i.isEven ? u * 2 : -u * 2,
            o.width / 6 - u / 3,
            0,
          );
        }
        c.drawPath(
          w,
          Paint()
            ..color = const Color(0xFF3F9FD1)
            ..style = PaintingStyle.stroke
            ..strokeWidth = u * 1.4
            ..strokeCap = StrokeCap.round,
        );
      case 'hill':
        for (var i = 0; i < 5; i++) {
          c.drawCircle(at(), u, Paint()..color = Colors.white70);
        }
      case 'cape':
        for (var i = 0; i < 5; i++) {
          _star(c, at(), u * 0.9);
        }
      case 'lighthouse':
        final b = Rect.fromCenter(
          center: o.center,
          width: u * 3,
          height: u * 7,
        );
        c.drawRect(b, Paint()..color = Colors.white);
        c.drawRect(
          Rect.fromLTWH(b.left, b.top + u * 2, b.width, u * 1.2),
          Paint()..color = const Color(0xFFE25B4B),
        );
        c.drawCircle(
          b.topCenter,
          u * 1.4,
          Paint()..color = const Color(0xFFFFE27A),
        );
    }
  }

  static void _star(Canvas c, Offset p, double r) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final a = -math.pi / 2 + i * math.pi / 5;
      final rr = i.isEven ? r : r * 0.45;
      final q = p + Offset(math.cos(a) * rr, math.sin(a) * rr);
      i == 0 ? path.moveTo(q.dx, q.dy) : path.lineTo(q.dx, q.dy);
    }
    c.drawPath(path, Paint()..color = const Color(0xFFFFF3A8));
  }

  @override
  bool shouldRepaint(IslandBasePainter old) => old.unlocked != unlocked;
}

/// まだ開いていないエリアを覆う霧（やさしい白とうすむらさきの雲）。
/// [clearing] のエリアは [progress]（0→1）で晴れていく（発見の演出）。
class IslandFogPainter extends CustomPainter {
  IslandFogPainter({
    required this.covered,
    this.clearing = const {},
    this.progress = 0,
    this.drift = 0,
  });

  /// 霧で覆うエリア（まだ開いていない＋晴れている途中）
  final Set<String> covered;
  final Set<String> clearing;
  final double progress;

  /// ゆっくり揺れる（0〜1 のくり返し）
  final double drift;

  @override
  void paint(Canvas canvas, Size s) {
    for (final a in IslandCatalog.areas) {
      if (!covered.contains(a.id)) continue;
      final t = clearing.contains(a.id) ? Curves.easeIn.transform(progress) : 0;
      if (t >= 1) continue;
      final c = Offset(a.center.dx * s.width, a.center.dy * s.height);
      final base = a.radius * s.width;
      final rnd = math.Random(a.id.hashCode);
      for (var i = 0; i < 9; i++) {
        final ang = i / 9 * math.pi * 2 + rnd.nextDouble();
        final dist = base * (0.25 + rnd.nextDouble() * 0.75);
        final sway = math.sin((drift + i / 9) * math.pi * 2) * base * 0.04;
        // 晴れるときは外へ広がりながら薄くなる
        final out = 1 + t * 0.9;
        final p =
            c +
            Offset(
              math.cos(ang) * dist * out + sway,
              math.sin(ang) * dist * 0.75 * out,
            );
        final r = base * (0.55 + rnd.nextDouble() * 0.35) * (1 + t * 0.3);
        final alpha = (1 - t) * (i.isEven ? 0.95 : 0.85);
        canvas.drawCircle(
          p + Offset(0, r * 0.12),
          r,
          Paint()
            ..color = const Color(0xFFC9C3E6).withValues(alpha: alpha * 0.6)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
        );
        canvas.drawCircle(
          p,
          r,
          Paint()
            ..color = Colors.white.withValues(alpha: alpha)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
        );
      }
    }
  }

  @override
  bool shouldRepaint(IslandFogPainter old) =>
      old.covered != covered ||
      old.clearing != clearing ||
      old.progress != progress ||
      old.drift != drift;
}
