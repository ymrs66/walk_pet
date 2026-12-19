import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../domain/pets/scene.dart';

/// ホームの演出を、**同時に 1 つだけ**出す係（Phase 6-7。決まりは `domain/pets/scene.dart`）。
///
/// - セリフは演出の一部。演出が終わる・ほかの演出に替わる・[stop] すると、必ず一緒に消える
/// - 強い演出の途中に、弱い演出は始まらない（[play] は false を返し、何も変えない）
/// - 待ち行列は持たない。終わったら [onEnd] で、**そのときの状態**から選びなおす（古い状態に戻らない）
/// - タイマーは演出 1 つにつき 1 回だけ。何も出していないときは、何も動かない
class SceneDirector extends ChangeNotifier {
  SceneDirector({required this.onClear, required this.onEnd});

  /// 前の演出の表情・動きを片づける（終わるとき・替わるとき）
  final VoidCallback onClear;

  /// 演出が最後まで終わった（つづきがないとき）
  final VoidCallback onEnd;

  PetScene? _now;
  Timer? _timer;
  VoidCallback? _next;

  PetScene? get now => _now;
  SceneRank? get rank => _now?.rank;
  String get line => _now?.line ?? '';

  /// この演出の間は、その場から動かない
  bool get still => _now?.still ?? false;

  /// 始める。[start] には、表情・動きを続ける長さ（= この演出の長さ）を渡す。
  /// [next]：最後まで終わったときの、つづき（途中で替わったら呼ばない）
  bool play(
    PetScene scene, {
    void Function(Duration length)? start,
    VoidCallback? next,
    bool slow = false,
  }) {
    if (!SceneRules.canReplace(rank, scene.rank)) return false;
    _timer?.cancel();
    onClear();
    final d = scene.length(slow: slow);
    _now = scene;
    _next = next;
    _timer = Timer(d, _finish);
    start?.call(d);
    notifyListeners();
    return true;
  }

  void _finish() {
    final next = _next;
    _clear();
    if (next != null) {
      next();
    } else {
      onEnd();
    }
    notifyListeners();
  }

  /// すぐにやめる（ほかの画面・広告・進化・裏に回った・ペットを替えた）
  void stop() {
    if (_now == null) return;
    _clear();
    notifyListeners();
  }

  /// [rank] か、それより弱い演出だけをやめる（状態が変わったとき）
  void dropFrom(SceneRank rank) {
    if (_now != null && _now!.rank.index >= rank.index) stop();
  }

  void _clear() {
    _timer?.cancel();
    _timer = null;
    _now = null;
    _next = null;
    onClear();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
