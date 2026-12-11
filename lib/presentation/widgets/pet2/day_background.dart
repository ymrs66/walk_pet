import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 時間帯（ホームの背景・ねむり）
enum DayPhase { morning, day, evening, night }

extension DayPhaseX on DayPhase {
  static DayPhase of(DateTime t) {
    final h = t.hour;
    if (h >= 5 && h < 10) return DayPhase.morning;
    if (h >= 10 && h < 16) return DayPhase.day;
    if (h >= 16 && h < 19) return DayPhase.evening;
    return DayPhase.night;
  }

  String get label => switch (this) {
    DayPhase.morning => 'あさ',
    DayPhase.day => 'ひる',
    DayPhase.evening => 'ゆうがた',
    DayPhase.night => 'よる',
  };

  bool get isDark => this == DayPhase.night;
}

/// 時間帯の背景（グラデーションと図形だけ。画像は使わない）
class DayBackground extends StatelessWidget {
  const DayBackground({super.key, required this.phase});
  final DayPhase phase;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _SkyPainter(phase), child: const SizedBox.expand());
}

class _SkyPainter extends CustomPainter {
  _SkyPainter(this.phase);
  final DayPhase phase;

  List<Color> get _sky => switch (phase) {
    DayPhase.morning => const [Color(0xFFFFE3C2), Color(0xFFCDEBFF)],
    DayPhase.day => const [Color(0xFF8FD3FF), Color(0xFFD9F3FF)],
    DayPhase.evening => const [Color(0xFFFF9E7A), Color(0xFFFFD7A0)],
    DayPhase.night => const [Color(0xFF1E2552), Color(0xFF3F4A86)],
  };

  List<Color> get _hills => switch (phase) {
    DayPhase.morning => const [Color(0xFFB8E3A0), Color(0xFF8FD07D)],
    DayPhase.day => const [Color(0xFFA6E08C), Color(0xFF79C765)],
    DayPhase.evening => const [Color(0xFFC9B27A), Color(0xFFA08A5A)],
    DayPhase.night => const [Color(0xFF3C5A5C), Color(0xFF2C4446)],
  };

  @override
  void paint(Canvas canvas, Size s) {
    final rect = Offset.zero & s;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: _sky,
        ).createShader(rect),
    );
    // 太陽・月・星
    switch (phase) {
      case DayPhase.night:
        final r = math.Random(7);
        final star = Paint()..color = Colors.white.withValues(alpha: 0.8);
        for (var i = 0; i < 40; i++) {
          canvas.drawCircle(
            Offset(r.nextDouble() * s.width, r.nextDouble() * s.height * 0.55),
            0.8 + r.nextDouble() * 1.6,
            star,
          );
        }
        final moon = Offset(s.width * 0.8, s.height * 0.14);
        canvas.drawCircle(moon, 26, Paint()..color = const Color(0xFFFFF4C4));
        canvas.drawCircle(
          moon + const Offset(10, -6),
          22,
          Paint()..color = _sky.first,
        );
      case DayPhase.evening:
        canvas.drawCircle(
          Offset(s.width * 0.2, s.height * 0.5),
          46,
          Paint()..color = const Color(0xFFFFE08A).withValues(alpha: 0.9),
        );
      case DayPhase.morning:
      case DayPhase.day:
        final sun = Offset(
          s.width * (phase == DayPhase.morning ? 0.18 : 0.82),
          s.height * (phase == DayPhase.morning ? 0.22 : 0.1),
        );
        canvas.drawCircle(
          sun,
          44,
          Paint()..color = const Color(0xFFFFF6B0).withValues(alpha: 0.6),
        );
        canvas.drawCircle(sun, 30, Paint()..color = const Color(0xFFFFE066));
        final cloud = Paint()..color = Colors.white.withValues(alpha: 0.85);
        for (final c in [
          Offset(s.width * 0.55, s.height * 0.16),
          Offset(s.width * 0.25, s.height * 0.32),
        ]) {
          canvas.drawCircle(c, 18, cloud);
          canvas.drawCircle(c + const Offset(20, -8), 22, cloud);
          canvas.drawCircle(c + const Offset(42, 0), 16, cloud);
        }
    }
    // 丘
    final back = Path()
      ..moveTo(0, s.height * 0.66)
      ..quadraticBezierTo(
        s.width * 0.3,
        s.height * 0.56,
        s.width * 0.62,
        s.height * 0.64,
      )
      ..quadraticBezierTo(
        s.width * 0.85,
        s.height * 0.69,
        s.width,
        s.height * 0.6,
      )
      ..lineTo(s.width, s.height)
      ..lineTo(0, s.height)
      ..close();
    canvas.drawPath(back, Paint()..color = _hills.first);
    final front = Path()
      ..moveTo(0, s.height * 0.76)
      ..quadraticBezierTo(
        s.width * 0.5,
        s.height * 0.68,
        s.width,
        s.height * 0.76,
      )
      ..lineTo(s.width, s.height)
      ..lineTo(0, s.height)
      ..close();
    canvas.drawPath(front, Paint()..color = _hills.last);
  }

  @override
  bool shouldRepaint(_SkyPainter old) => old.phase != phase;
}
