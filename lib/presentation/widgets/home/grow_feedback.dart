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
        child: Text(
          'そだち +$amount',
          key: const Key('grow-float'),
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: Color(0xFF3A8A3A),
            shadows: [Shadow(color: Colors.white, blurRadius: 4)],
          ),
        ),
      ),
    );
  }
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
