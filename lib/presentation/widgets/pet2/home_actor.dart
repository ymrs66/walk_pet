import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../domain/pets/home_life.dart';
import '../../../domain/pets/species.dart';

/// 行動の 1 歩ぶん（順番に実行する）
sealed class ActStep {
  const ActStep();
}

/// [u] まで歩く。u は −1（左の端）〜1（右の端）。1 を超えると画面の外
class WalkTo extends ActStep {
  const WalkTo(this.u, {this.depth, this.speed = 1});
  final double u;

  /// 0 手前 〜 1 奥。null は今のまま
  final double? depth;
  final double speed;
}

class Pause extends ActStep {
  const Pause(this.seconds);
  final double seconds;
}

class Gesture extends ActStep {
  const Gesture(this.gesture);
  final PetGesture gesture;
}

/// 座ってくつろぐ（[seconds] のあと、立ち上がる）
class Sit extends ActStep {
  const Sit(this.seconds);
  final double seconds;
}

/// 向きを変える（−1 左・1 右）
class Face extends ActStep {
  const Face(this.dir);
  final double dir;
}

/// セリフ・記号・表情など、その場で終わること
class Do extends ActStep {
  const Do(this.run);
  final VoidCallback run;
}

/// ホームで動くペット 1 匹分の、場所・向き・歩き（Phase 6-6a）。
///
/// 描画もタイマーも持たない。[tick] に進んだ時間を渡すと 1 コマ進む。[busy] が false なら
/// 何もすることがないので、呼ぶ側はコマ送りを止めてよい。
class HomeActor extends ChangeNotifier {
  HomeActor({double u = 0, this.depth = 0}) : _u = u;

  double _u;

  /// 場所（−1〜1）
  double get u => _u;
  double depth;

  /// 向き（−1〜1 のあいだをなめらかに変わる。1 = もとの絵のまま）
  double facing = 1;
  double _faceTo = 1;

  /// 歩きの進み具合（足ぶみ 1 回で 1 増える）
  double stride = 0;

  /// 歩いているか（0〜1。動き出し・止まるときになめらかに）
  double gait = 0;

  /// 進む向き（前のめり用）
  double lean = 0;

  /// 1 秒に進む u（[setPace]）
  double _pace = 0.4;
  double _cadence = 2.4;

  /// 座りぐあい（0 立っている 〜 1 座っている。0.5 で絵が入れ替わる）
  double sitting = 0;

  /// 横向きの歩きの絵を出してよいか：向きを変えおわって、進んでいる間だけ
  bool get stepping => _stepping;
  bool _stepping = false;

  /// 歩きの絵の何枚目か（足が地面に着くたびに入れ替わる）
  bool get otherFoot => stride.floor().isOdd;

  /// 歩きの絵 ↔ 正面の絵が入れ替わった直後の、小さな沈みこみ（1 → 0）
  double settle = 0;

  final _queue = <ActStep>[];
  ActStep? _now;
  double _left = 0;
  double _walkSpeed = 1;

  /// しぐさを始める（LivelyPet へ）
  void Function(PetGesture g)? onGesture;

  bool get walking => _now is WalkTo;

  /// 走っている（確認用）
  bool get running => walking && _walkSpeed >= 1.8;

  /// 座っている最中（立ち上がるとちゅうは含まない）
  bool get resting => _now is Sit;

  /// しぐさ・移動などの途中
  bool get acting => _now != null || _queue.isNotEmpty;
  bool get busy =>
      acting ||
      gait > 0.001 ||
      (facing - _faceTo).abs() > 0.001 ||
      lean != 0 ||
      sitting > 0 ||
      settle > 0 ||
      _stepping;

  /// [unitsPerSecond]：1 秒に進む u。[cadence]：1 秒の足ぶみの回数
  void setPace(double unitsPerSecond, double cadence) {
    _pace = unitsPerSecond;
    _cadence = cadence;
  }

  void run(List<ActStep> steps) {
    _queue
      ..clear()
      ..addAll(steps);
    _now = null;
  }

  /// いまの行動をやめて、その場に止まる（ユーザーの操作を優先）
  void halt() {
    _queue.clear();
    _now = null;
  }

  /// すぐにその場所へ（動きを減らす設定・登場の準備）
  void place(double u, {double? depth}) {
    halt();
    _u = u;
    if (depth != null) this.depth = depth;
    gait = lean = sitting = settle = 0;
    _stepping = false;
    notifyListeners();
  }

  void _next() {
    while (_now == null && _queue.isNotEmpty) {
      final s = _queue.removeAt(0);
      switch (s) {
        case Do():
          s.run();
        case Face():
          _faceTo = s.dir;
          _now = s;
          _left = 0.25;
        case Pause():
          _now = s;
          _left = s.seconds;
        case Sit():
          _now = s;
          _left = s.seconds;
        case Gesture():
          onGesture?.call(s.gesture);
          _now = s;
          _left = s.gesture.ms / 1000;
        case WalkTo():
          _now = s;
          _walkSpeed = s.speed;
          if ((s.u - _u).abs() > 0.02) _faceTo = s.u > _u ? 1 : -1;
      }
    }
  }

  static double _toward(double v, double to, double step) =>
      (to - v).abs() <= step ? to : v + step * (to - v).sign;

  void tick(double dt) {
    if (_now == null) _next();
    final s = _now;
    var moving = false;
    if (s is WalkTo) {
      final left = s.u - _u;
      final to = s.depth ?? depth;
      // 着く手前で、ゆっくりに
      final ease = (left.abs() / (_pace * 0.45)).clamp(0.35, 1.0);
      // 向きを変えおわるまでは、進まない（うしろ向きにすべらない）
      // 座っていたら、立ち上がってから
      final turned = (facing - _faceTo).abs() < 0.6 && sitting == 0 ? 1.0 : 0.0;
      _u = _toward(_u, s.u, _pace * _walkSpeed * ease * turned * dt);
      depth = _toward(depth, to, 0.5 * turned * dt);
      moving = (s.u - _u).abs() > 0.001 || (to - depth).abs() > 0.001;
      if (!moving) _now = null;
    } else if (s != null) {
      _left -= dt;
      if (_left <= 0) _now = null;
    }
    facing = _toward(facing, _faceTo, 9 * dt);
    sitting = _toward(sitting, s is Sit && _now != null ? 1 : 0, dt / 0.5);
    final step = moving && sitting == 0 && (facing - _faceTo).abs() < 0.6;
    settle = step == _stepping ? math.max(0, settle - 5 * dt) : 1;
    _stepping = step;
    if (moving && sitting == 0) {
      gait = math.min(1, gait + 6 * dt);
      stride += _cadence * math.sqrt(_walkSpeed) * dt;
    } else if (gait > 0) {
      // 足が地面に着くまで（1 歩の終わりまで）進めてから止まる
      gait = math.max(0, gait - 5 * dt);
      if (gait == 0) stride = 0;
    }
    final l = s is WalkTo && moving ? _faceTo * math.min(1.6, _walkSpeed) : 0.0;
    lean = _toward(lean, l, 5 * dt);
    notifyListeners();
  }

  /// 座る・立つときの伸び縮み（0.5 で絵が入れ替わる）。立った絵を縮めた高さと、座った絵の
  /// 高さ（立った絵の約 81%）が、入れ替わる瞬間にそろう。[seated]：座った絵を出しているか
  /// [tall]：座っても頭の高さがほとんど変わらない絵（ゆめのすがた）。縮みすぎて、入れ替わりで
  /// 急に伸びて見えないようにする
  ({double sx, double sy}) sitPose({required bool seated, bool tall = false}) {
    if (sitting == 0) return (sx: 1, sy: 1);
    double ease(double v) => v * v * (3 - 2 * v);
    if (tall) {
      final q = ease(1 - (sitting * 2 - 1).abs().clamp(0.0, 1.0));
      return (sx: 1 + 0.02 * q, sy: 1 - 0.04 * q);
    }
    if (seated) {
      final q = 1 - ease(((sitting - 0.5) * 2).clamp(0.0, 1.0));
      return (sx: 1 + 0.02 * q, sy: 1 + 0.04 * q);
    }
    final q = ease((sitting * 2).clamp(0.0, 1.0));
    return (sx: 1 + 0.05 * q, sy: 1 - 0.16 * q);
  }

  /// 歩いているときの、体の動き（[size] はペットの大きさ）。足ぶみのたびに地面に着く。
  /// [drawn]：歩きの絵がある。脚の動きは絵が見せるので、体は揺らさず、足も地面から離さない
  ({double dy, double rot, double sx, double sy}) pose(
    IdleStyle style,
    double size, {
    bool drawn = false,
  }) {
    if (drawn) {
      final up = gait == 0 ? 0.0 : math.sin(stride * math.pi).abs() * gait;
      final low = settle * settle;
      return (
        dy: 0,
        rot: lean * 0.015,
        sx: 1 + 0.025 * low,
        sy: 1 + 0.012 * up - 0.045 * low,
      );
    }
    if (gait == 0) return (dy: 0, rot: 0, sx: 1, sy: 1);
    final beat = stride * math.pi;
    final up = math.sin(beat).abs();
    final side = math.sin(beat);
    final (hop, roll) = switch (style) {
      IdleStyle.hop => (0.06, 0.02),
      IdleStyle.waddle => (0.03, 0.075),
      IdleStyle.sway => (0.022, 0.05),
      IdleStyle.float => (0.02, 0.02),
      IdleStyle.roll => (0.02, 0.09),
    };
    return (
      dy: -up * hop * size * gait,
      rot: (side * roll + lean * 0.035) * gait,
      sx: 1 + (1 - up) * 0.025 * gait,
      sy: 1 - (1 - up) * 0.03 * gait,
    );
  }
}

/// しぐさの形（[v] は 0〜1）。はじめと終わりは、もとの姿にもどる
({double dx, double dy, double rot, double sx, double sy, double face})
gesturePose(PetGesture g, double v, double dir) {
  const still = (dx: 0.0, dy: 0.0, rot: 0.0, sx: 1.0, sy: 1.0, face: 1.0);
  if (v <= 0 || v >= 1) return still;
  final s = math.sin(math.pi * v);
  // すっと動いて、しばらく保ち、すっともどる
  final hold = math.min(1.0, math.min(v, 1 - v) / 0.22);
  final h = hold * hold * (3 - 2 * hold);
  double wave(double n) => math.sin(v * math.pi * 2 * n);
  ({double dx, double dy, double rot, double sx, double sy, double face}) p({
    double dx = 0,
    double dy = 0,
    double rot = 0,
    double sx = 1,
    double sy = 1,
    double face = 1,
  }) => (dx: dx, dy: dy, rot: rot, sx: sx, sy: sy, face: face);
  return switch (g) {
    PetGesture.tilt => p(rot: dir * 0.1 * h),
    // 片方を見て、もう片方を見る（向きを変える）
    PetGesture.lookAround => p(
      rot: 0.06 * wave(1) * dir,
      dx: 0.02 * wave(1) * dir,
      face: _lookFace(v),
    ),
    PetGesture.hop => p(dy: -0.09 * s, sx: 1 - 0.03 * s, sy: 1 + 0.04 * s),
    PetGesture.stretch => p(
      sx: 1 - 0.05 * h,
      sy: 1 + 0.09 * h,
      rot: dir * 0.02 * wave(2) * h,
    ),
    PetGesture.crouch => p(sx: 1 + 0.06 * h, sy: 1 - 0.1 * h),
    PetGesture.lookUp => p(rot: -dir * 0.07 * h, sy: 1 + 0.035 * h),
    PetGesture.sway => p(rot: 0.07 * wave(2) * h, dx: 0.015 * wave(2) * h),
    PetGesture.nod => p(sy: 1 - 0.05 * math.sin(v * math.pi * 2).abs()),
    PetGesture.shiver => p(dx: 0.018 * math.sin(v * math.pi * 12) * (1 - v)),
  };
}

/// きょろきょろ：左を向く → もどる（0.25 と 0.6 のあたりで、くるっと向きを変える）
double _lookFace(double v) {
  double flip(double at) => ((v - at) / 0.06).clamp(0.0, 1.0) * 2;
  return 1 - flip(0.3) + flip(0.66);
}
