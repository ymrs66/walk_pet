import 'dart:math' as math;

import 'package:flutter/material.dart';

/// ごはんで育ったことを、そっと伝える（Ver.2.1。報告書 171 §3-6）。
///
/// - [GrowFloat]：ペットの上に「そだち +120」が浮かんで消える（約 1.4 秒。音なし）
/// - [GrowPulse]：成長ゲージのまわりが一度だけ光る
///
/// どちらも [key] を替えると最初からやり直す（ごはんのたびに 1 回）。
/// 動きを減らす設定では、動かさずに短く出すだけにする。押せない（下の操作をじゃましない）
class GrowFloat extends StatelessWidget {
  const GrowFloat({super.key, required this.amount});
  final int amount;

  static const length = Duration(milliseconds: 1400);

  @override
  Widget build(BuildContext context) {
    if (amount <= 0) return const SizedBox.shrink();
    final still = MediaQuery.of(context).disableAnimations;
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: length,
        builder: (context, t, child) {
          // はじめの 15% で出て、最後の 30% で消える
          final opacity = t < 0.15
              ? t / 0.15
              : t > 0.7
              ? (1 - t) / 0.3
              : 1.0;
          return Opacity(
            opacity: opacity.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, still ? 0 : -28 * t),
              child: child,
            ),
          );
        },
        // 背景が明るい景色でも読めるように、白いふちの札にする。
        // 置き場所より広いときは、切らずに縮める
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF8BC48B)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Text(
                'そだち +$amount',
                key: const Key('grow-float'),
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF3A8A3A),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「そだち +N」の置き場所（Ver.2.1）。札の中心を、ペットの中心から [rightOfCenter] 右、
/// 下から [bottom] に置く。ただし、札がはみ出すときは、上下左右とも [margin] の内側へ寄せる。
/// 札が画面より広いときは、画面の幅に合わせて縮める（[GrowFloat] の中の FittedBox）
class GrowFloatLayout extends SingleChildLayoutDelegate {
  const GrowFloatLayout({
    required this.rightOfCenter,
    required this.bottom,
    this.margin = 4,
  });

  final double rightOfCenter;
  final double bottom;
  final double margin;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        Size(
          math.max(0, constraints.maxWidth - margin * 2),
          math.max(0, constraints.maxHeight - margin * 2),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    double fit(double v, double max) =>
        v.clamp(margin, math.max(margin, max - margin)).toDouble();
    final x = size.width / 2 + rightOfCenter - childSize.width / 2;
    final y = size.height - bottom - childSize.height;
    return Offset(
      fit(x, size.width - childSize.width),
      fit(y, size.height - childSize.height),
    );
  }

  @override
  bool shouldRelayout(GrowFloatLayout old) =>
      old.rightOfCenter != rightOfCenter ||
      old.bottom != bottom ||
      old.margin != margin;
}

class GrowPulse extends StatelessWidget {
  const GrowPulse({super.key, required this.active, required this.child});

  /// false なら何もしない（そのまま [child]）
  final bool active;
  final Widget child;

  static const length = Duration(milliseconds: 1200);

  @override
  Widget build(BuildContext context) {
    if (!active) return child;
    final still = MediaQuery.of(context).disableAnimations;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: length,
      child: child,
      builder: (context, t, child) {
        // 動きを減らす：明るさを変えずに、終わるまで同じふちを出す
        final glow = still
            ? (t < 1 ? 1.0 : 0.0)
            : (t < 0.5 ? t * 2 : (1 - t) * 2);
        return DecoratedBox(
          key: const Key('grow-pulse'),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            boxShadow: [
              if (glow > 0)
                BoxShadow(
                  color: const Color(0xFFFFD000).withValues(alpha: 0.7 * glow),
                  blurRadius: 10 * glow,
                  spreadRadius: 2 * glow,
                ),
            ],
          ),
          child: child,
        );
      },
    );
  }
}
