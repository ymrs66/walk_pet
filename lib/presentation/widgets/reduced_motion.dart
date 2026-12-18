import 'package:flutter/widgets.dart';

/// 「動きを減らす」設定を、iPhone と Android で同じに扱う。
///
/// Android の設定は [MediaQueryData.disableAnimations] に入るが、iPhone の「視差効果を減らす」は
/// 別の値（reduceMotion）で届き、MediaQuery には入らない。ここでまとめるので、
/// 各画面は MediaQuery の disableAnimations だけを見ればよい。
class ReducedMotionScope extends StatefulWidget {
  const ReducedMotionScope({super.key, required this.child});
  final Widget child;

  @override
  State<ReducedMotionScope> createState() => _ReducedMotionScopeState();
}

class _ReducedMotionScopeState extends State<ReducedMotionScope>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // アプリを開いたまま設定を変えて戻ったとき
  @override
  void didChangeAccessibilityFeatures() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final reduce = View.of(
      context,
    ).platformDispatcher.accessibilityFeatures.reduceMotion;
    return MediaQuery(
      data: media.copyWith(
        disableAnimations: media.disableAnimations || reduce,
      ),
      child: widget.child,
    );
  }
}
