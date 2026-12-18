import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../domain/pets/home_life.dart';
import 'day_background.dart';

/// 空の動き（Phase 6-6b）：ゆっくり流れる雲・ときどき流れ星。背景の絵の上、ペットのうしろ。
///
/// - 雲は多くて 1 つ。流れおわったら、しばらく何も動かない（そのあいだはコマ送りも止める）
/// - 雲はゆっくりなので、1 秒に 15 回ほどしか描き直さない
/// - [active] が false（ほかのタブ・広告・裏）・動きを減らす設定では、何も動かさない
class HomeSky extends StatefulWidget {
  const HomeSky({
    super.key,
    required this.controller,
    required this.phase,
    required this.active,
    required this.top,
    required this.bottom,
  });

  final HomeSkyController controller;
  final DayPhase phase;
  final bool active;

  /// 空の範囲（上からの高さ）
  final double top;
  final double bottom;

  @override
  State<HomeSky> createState() => _HomeSkyState();
}

class HomeSkyController {
  _HomeSkyState? _state;

  /// 流れ星を 1 つ
  void star() => _state?._startStar();

  /// 雲を 1 つ（開発・確認用）
  void cloud() => _state?._startCloud();

  bool get moving => _state?._ticker.isActive ?? false;
}

class _Cloud {
  _Cloud(this.y, this.scale, this.dir, this.speed);

  /// 高さ（空の範囲の中の 0〜1）
  final double y;
  final double scale;
  final double dir;
  final double speed;

  /// 進んだ距離
  double moved = 0;
}

class _HomeSkyState extends State<HomeSky> with SingleTickerProviderStateMixin {
  final _rand = math.Random();
  final _repaint = ValueNotifier(0);
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  double _since = 0;
  Timer? _next;
  _Cloud? _cloud;
  double? _star;
  double _starX = 0.5;
  double _width = 400;

  bool get _reduced => MediaQuery.of(context).disableAnimations;

  @override
  void initState() {
    super.initState();
    widget.controller._state = this;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync(first: true);
  }

  @override
  void didUpdateWidget(HomeSky old) {
    super.didUpdateWidget(old);
    widget.controller._state = this;
    _sync();
  }

  void _sync({bool first = false}) {
    if (!widget.active || _reduced) {
      _next?.cancel();
      _next = null;
      _ticker.stop();
      if (_reduced) _cloud = null;
      _star = null;
      return;
    }
    if (_cloud != null) {
      _run();
    } else if (_next == null) {
      _schedule(
        first
            ? Duration(seconds: 2 + _rand.nextInt(6))
            : HomeLife.gapFor(_rand, HomeLife.cloudMin, HomeLife.cloudMax),
      );
    }
  }

  void _schedule(Duration d) {
    _next?.cancel();
    _next = Timer(d, () {
      _next = null;
      _startCloud();
    });
  }

  void _startCloud() {
    if (!mounted || !widget.active || _reduced || _cloud != null) return;
    _next?.cancel();
    _next = null;
    _cloud = _Cloud(
      _rand.nextDouble(),
      0.75 + _rand.nextDouble() * 0.5,
      _rand.nextBool() ? 1 : -1,
      7 + _rand.nextDouble() * 4,
    );
    _run();
  }

  void _startStar() {
    if (!mounted || !widget.active || _reduced) return;
    _starX = 0.45 + _rand.nextDouble() * 0.45;
    _star = 0;
    _run();
  }

  void _run() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration now) {
    final dt = math.min(0.05, (now - _last).inMicroseconds / 1e6);
    _last = now;
    _since += dt;
    final c = _cloud;
    if (c != null) {
      c.moved += c.speed * dt;
      if (c.moved > _width + _CloudShape.width * c.scale * 2) {
        _cloud = null;
        _schedule(HomeLife.gapFor(_rand, HomeLife.cloudMin, HomeLife.cloudMax));
      }
    }
    if (_star case final s?) {
      _star = s + dt / 0.9;
      if (_star! >= 1) _star = null;
    }
    if (_star != null || _since >= 1 / 15 || _cloud == null) {
      _since = 0;
      _repaint.value++;
    }
    if (_cloud == null && _star == null) _ticker.stop();
  }

  @override
  void dispose() {
    if (widget.controller._state == this) widget.controller._state = null;
    _next?.cancel();
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, box) {
          _width = box.maxWidth;
          return CustomPaint(
            size: Size.infinite,
            painter: _SkyMotionPainter(this, widget, _repaint),
          );
        },
      ),
    ),
  );
}

class _CloudShape {
  static const width = 96.0;

  static Path at(Offset o, double k) {
    Path oval(double x, double y, double w, double h) => Path()
      ..addOval(
        Rect.fromCenter(
          center: o + Offset(x, y) * k,
          width: w * k,
          height: h * k,
        ),
      );
    var p = oval(0, -10, 44, 40);
    for (final q in [
      oval(-24, -2, 36, 28),
      oval(24, -3, 38, 30),
      Path()..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            o.dx - 46 * k,
            o.dy - 4 * k,
            o.dx + 46 * k,
            o.dy + 13 * k,
          ),
          Radius.circular(9 * k),
        ),
      ),
    ]) {
      p = Path.combine(PathOperation.union, p, q);
    }
    return p;
  }
}

class _SkyMotionPainter extends CustomPainter {
  _SkyMotionPainter(this.state, this.sky, Listenable repaint)
    : super(repaint: repaint);
  final _HomeSkyState state;
  final HomeSky sky;

  /// 時間帯の色（背景の絵の雲になじませる。夜は、うっすら）
  Color get _color => switch (sky.phase) {
    DayPhase.morning => const Color(0xD9FFFAF0),
    DayPhase.day => const Color(0xE6FFFFFF),
    DayPhase.evening => const Color(0xB3FFE3CC),
    DayPhase.night => const Color(0x3D9AA6DA),
  };

  @override
  void paint(Canvas canvas, Size s) {
    final h = math.max(0.0, sky.bottom - sky.top);
    if (state._cloud case final c?) {
      final out = _CloudShape.width * c.scale;
      final x = c.dir > 0 ? -out + c.moved : s.width + out - c.moved;
      canvas.drawPath(
        _CloudShape.at(Offset(x, sky.top + h * c.y), c.scale),
        Paint()..color = _color,
      );
    }
    if (state._star case final v?) {
      final from = Offset(s.width * state._starX, sky.top);
      final way = Offset(-s.width * 0.34, h * 0.75 + 30);
      final head = from + way * v;
      final tail = from + way * math.max(0, v - 0.28);
      final a = math.sin(math.pi * v).clamp(0.0, 1.0);
      canvas
        ..drawLine(
          tail,
          head,
          Paint()
            ..strokeWidth = 2.4
            ..strokeCap = StrokeCap.round
            ..shader = LinearGradient(
              colors: [
                const Color(0x00FFFFFF),
                Color.fromRGBO(255, 250, 215, a),
              ],
              begin: Alignment.centerRight,
              end: Alignment.centerLeft,
            ).createShader(Rect.fromPoints(tail, head).inflate(1)),
        )
        ..drawCircle(
          head,
          2.6,
          Paint()..color = Color.fromRGBO(255, 252, 230, a),
        );
    }
  }

  @override
  bool shouldRepaint(_SkyMotionPainter old) =>
      old.sky.phase != sky.phase ||
      old.sky.top != sky.top ||
      old.sky.bottom != sky.bottom;
}
