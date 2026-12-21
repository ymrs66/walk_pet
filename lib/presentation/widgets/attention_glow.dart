import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../domain/home/attention.dart';
import '../providers/attention_provider.dart';

/// 大事な用件の強調（Ver.2.1 Step 1。報告書 165 §4）。包んだ帯・ボタンを、数秒だけ光らせる。
///
/// - 光らせてよいか・何回目かは [AttentionController] が決める（用件 1 つにつき 2 回まで、
///   次まで 30 分。**始める前に 1 回と保存する**ので、途中で止まっても続きからは再開しない）
/// - [canStart]：ほかの演出・お知らせ・ダイアログ・広告がなく、始めてよいとき
/// - [canContinue]：光っている途中で false になったら、すぐやめる（その回は終わり）
/// - 効果音は鳴らさない。押せる範囲・配置は変えない（光は外側に重ねるだけ）
/// - 動きを減らす設定では、動かさずに、濃い色と太いふちだけを同じ時間出す
class AttentionGlow extends ConsumerStatefulWidget {
  const AttentionGlow({
    super.key,
    required this.eventKey,
    required this.canStart,
    required this.canContinue,
    required this.child,
    this.radius = 14,
    this.check,
  });

  /// 用件の鍵（null なら光らせない）
  final String? eventKey;
  final bool canStart;
  final bool canContinue;
  final Widget child;
  final double radius;

  /// 光り始める直前に、いまの状態で確かめなおす（待っている間に広告などが始まったとき）
  final bool Function()? check;

  @override
  ConsumerState<AttentionGlow> createState() => _AttentionGlowState();
}

class _AttentionGlowState extends ConsumerState<AttentionGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: AttentionRules.length,
  );
  Timer? _wait;
  Timer? _end;
  Timer? _later;
  String? _playing;
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule();
  }

  @override
  void didUpdateWidget(AttentionGlow old) {
    super.didUpdateWidget(old);
    _schedule();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _end?.cancel();
    _later?.cancel();
    _c.dispose();
    super.dispose();
  }

  /// 配置の途中では setState しないので、次のフレームで確かめる
  void _schedule() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _sync();
  });

  void _sync() {
    final key = widget.eventKey;
    if (_playing != null) {
      if (key != _playing || !widget.canContinue) _stop();
      return;
    }
    if (key == null || !widget.canStart) {
      _wait?.cancel();
      return;
    }
    if (_wait?.isActive ?? false) return;
    final r = ref.read(attentionProvider)[key];
    if (!AttentionRules.canPlay(r, AppClock.now())) {
      // 30 分たったら、もう一度確かめる（画面がそのままでも）
      final next = AttentionRules.nextAt(r);
      _later?.cancel();
      if (next != null) {
        final d = next.difference(AppClock.now());
        _later = Timer(d.isNegative ? Duration.zero : d, _schedule);
      }
      return;
    }
    _wait = Timer(AttentionRules.delay, _start);
  }

  Future<void> _start() async {
    final key = widget.eventKey;
    if (!mounted || key == null || !widget.canStart) return;
    if (!(widget.check?.call() ?? true)) {
      _schedule();
      return;
    }
    // 先に 1 回と保存する（光っている途中で閉じられても、数えなおさない）
    if (!await ref.read(attentionProvider.notifier).begin(key)) return;
    if (!mounted || widget.eventKey != key || !widget.canContinue) return;
    _still = MediaQuery.of(context).disableAnimations;
    setState(() => _playing = key);
    _end = Timer(AttentionRules.length, _stop);
    if (!_still) _c.forward(from: 0);
  }

  void _stop() {
    _end?.cancel();
    _c
      ..stop()
      ..value = 0;
    if (mounted && _playing != null) setState(() => _playing = null);
    // 2 回目は 30 分たってから
    _schedule();
  }

  @override
  Widget build(BuildContext context) {
    if (_playing == null) return widget.child;
    final r = BorderRadius.circular(widget.radius);
    if (_still) {
      // 動きを減らす設定：濃い色・太いふち（動かない）
      return Stack(
        key: const Key('attention-still'),
        clipBehavior: Clip.none,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0x40FFC83D),
                  borderRadius: r,
                  border: Border.all(color: const Color(0xFFC98A10), width: 3),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return RepaintBoundary(
      key: const Key('attention-playing'),
      child: AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          final t = _c.value;
          // ゆっくり 3 回ふくらむ。最後は静かに消える
          final wave = math.sin(math.pi * ((t * 3) % 1));
          final fade = t < 0.85 ? 1.0 : (1 - t) / 0.15;
          final p = wave * fade;
          return Transform.scale(
            scale: 1 + 0.03 * p,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: r,
                        boxShadow: [
                          BoxShadow(
                            color: const Color(
                              0xFFFFC83D,
                            ).withValues(alpha: (0.25 + 0.55 * p) * fade),
                            blurRadius: 18,
                            spreadRadius: 2 + 3 * p,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                child!,
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: r,
                        color: const Color(
                          0xFFFFD54F,
                        ).withValues(alpha: 0.22 * p),
                        border: Border.all(
                          color: const Color(
                            0xFFE0A92E,
                          ).withValues(alpha: 0.5 + 0.5 * fade),
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(painter: _Sparkles(t, fade)),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// まわりのキラキラ（6 つ。少しずつずれて、またたく）
class _Sparkles extends CustomPainter {
  _Sparkles(this.t, this.fade);
  final double t;
  final double fade;

  static const _spots = [
    (0.04, -0.18, 0.0),
    (0.30, -0.28, 0.35),
    (0.88, -0.22, 0.7),
    (0.98, 0.95, 0.15),
    (0.55, 1.18, 0.5),
    (0.12, 1.08, 0.85),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = const Color(0xFFFFF6B0);
    final line = Paint()
      ..color = const Color(0xFFE0A92E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (final (x, y, phase) in _spots) {
      final s = math.sin(math.pi * ((t * 4 + phase) % 1));
      if (s <= 0.05) continue;
      final r = 7 * s * fade;
      final c = Offset(size.width * x, size.height * y);
      final path = Path();
      for (var i = 0; i < 8; i++) {
        final a = math.pi / 4 * i;
        final q = i.isEven ? r : r * 0.3;
        final pt = c + Offset(q * math.sin(a), -q * math.cos(a));
        i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
      }
      path.close();
      canvas
        ..drawPath(path, fill)
        ..drawPath(path, line);
    }
  }

  @override
  bool shouldRepaint(_Sparkles old) => old.t != t || old.fade != fade;
}
