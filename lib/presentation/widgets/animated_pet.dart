import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../data/models/pet.dart';
import '../../data/models/pet_emotion.dart';
import 'pet_display.dart';

/// ホーム画面のペット（基本アニメーションつき。Phase 1a 手順10）
///
/// - ふだん：ゆっくり呼吸する（下を軸に、わずかに伸び縮み）
/// - タップ：軽くジャンプする
/// - 目標到達（[celebrationCount] が増えたとき）：2回はねて、きらきらを出す
///
/// 止めるとき：
/// - アプリがバックグラウンド・非表示のとき（呼吸を止める）
/// - 別の画面が上に重なったとき（Flutter の TickerMode により自動で止まる）
/// - OS の「視差効果を減らす」「アニメーションを減らす」が有効なとき（動かさない）
///
/// 画像は [PetDisplay]（PetAssetResolver）が決めるため、絵を差し替えてもこのウィジェットは変えなくてよい。
class AnimatedPet extends StatefulWidget {
  final Pet pet;
  final PetEmotion emotion;
  final double size;

  /// 到達済みの目標の数。前回わかっていた数より増えたら喜ぶ。
  /// 歩数がまだわからないとき（読み込み中・取得失敗）は負の数を渡す（無視される）。
  final int celebrationCount;

  const AnimatedPet({
    super.key,
    required this.pet,
    required this.emotion,
    required this.size,
    this.celebrationCount = -1,
  });

  /// 画面の幅に合わせたペットの大きさ（160〜200px。とても狭い画面では 150px まで縮める）
  static double sizeFor(double availableWidth) =>
      (availableWidth * 0.55).clamp(150.0, 200.0).toDouble();

  @override
  State<AnimatedPet> createState() => AnimatedPetState();
}

class AnimatedPetState extends State<AnimatedPet>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const breathDuration = Duration(milliseconds: 2400);
  static const jumpDuration = Duration(milliseconds: 420);
  static const celebrateDuration = Duration(milliseconds: 1100);

  /// 呼吸を続ける時間。表示・タップ・アプリに戻ったときから数え、過ぎたら休む。
  /// 呼吸の間は毎フレーム描き直すため、ずっと動かすと電池を使う（総合レビューで追加）。
  static const breathActiveDuration = Duration(seconds: 30);

  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: breathDuration,
  );
  late final AnimationController _jump = AnimationController(
    vsync: this,
    duration: jumpDuration,
  );
  late final AnimationController _celebrate = AnimationController(
    vsync: this,
    duration: celebrateDuration,
  );

  bool _appVisible = true;
  bool _reduceMotion = false;
  Timer? _breathRestTimer;
  bool _resting = false;

  /// 最後にわかっていた到達済みの目標の数（起動直後の表示では喜ばないため、最初は null）
  int? _lastKnownCount;

  /// テスト用：呼吸のアニメーションが動いているか
  @visibleForTesting
  bool get isBreathing => _breath.isAnimating;

  /// テスト用：呼吸を休んでいるか
  @visibleForTesting
  bool get isResting => _resting;

  /// テスト用：タップのジャンプ中か
  @visibleForTesting
  bool get isJumping => _jump.isAnimating;

  /// テスト用：目標到達の演出中か
  @visibleForTesting
  bool get isCelebrating => _celebrate.isAnimating;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _appVisible = state == null || state == AppLifecycleState.resumed;
    if (widget.celebrationCount >= 0) _lastKnownCount = widget.celebrationCount;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _updateBreathing();
  }

  @override
  void didUpdateWidget(AnimatedPet oldWidget) {
    super.didUpdateWidget(oldWidget);
    final now = widget.celebrationCount;
    if (now < 0) return; // 歩数がわからないときは比べない
    final last = _lastKnownCount;
    if (last != null && now > last) _startCelebration();
    _lastKnownCount = now;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasVisible = _appVisible;
    _appVisible = state == AppLifecycleState.resumed;
    if (_appVisible && !wasVisible) _wakeUp(); // アプリに戻ったら、また呼吸する
    _updateBreathing();
  }

  /// 休んでいた呼吸を再開し、休むまでの時間を数え直す
  void _wakeUp() {
    _resting = false;
    _breathRestTimer?.cancel();
    _breathRestTimer = null;
  }

  void _updateBreathing() {
    final shouldBreathe = _appVisible && !_reduceMotion && !_resting;
    if (shouldBreathe && !_breath.isAnimating) {
      _breath.repeat(reverse: true);
      _breathRestTimer ??= Timer(breathActiveDuration, _rest);
    } else if (!shouldBreathe && _breath.isAnimating) {
      _breath.stop();
      _breath.value = 0;
    }
    if (!shouldBreathe) {
      _breathRestTimer?.cancel();
      _breathRestTimer = null;
    }
  }

  void _rest() {
    _breathRestTimer = null;
    if (!mounted) return;
    _resting = true;
    _updateBreathing();
  }

  void _onTap() {
    if (_reduceMotion) return;
    _jump.forward(from: 0);
    _wakeUp();
    _updateBreathing();
  }

  void _startCelebration() {
    // 動きを減らす設定でも、きらきら（表示だけ）は出す
    _celebrate.forward(from: 0);
    _wakeUp();
    _updateBreathing();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _breathRestTimer?.cancel();
    _breath.dispose();
    _jump.dispose();
    _celebrate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final pet = PetDisplay(
      pet: widget.pet,
      emotion: widget.emotion,
      size: size,
    );

    return Semantics(
      label: '${widget.pet.name}（タップするとはねます）',
      child: GestureDetector(
        key: const Key('animated_pet'),
        behavior: HitTestBehavior.opaque,
        onTap: _onTap,
        // 動く範囲だけを描き直す（ホーム全体を毎フレーム描き直さない）
        child: RepaintBoundary(
          child: SizedBox(
            width: size,
            height: size + 16, // ジャンプの分の余白
            child: AnimatedBuilder(
              animation: Listenable.merge([_breath, _jump, _celebrate]),
              child: pet,
              builder: (context, child) {
                final breath = Curves.easeInOut.transform(_breath.value);
                final scaleY = 1.0 + 0.03 * breath;
                final scaleX = 1.0 - 0.01 * breath;
                // ジャンプ：半周期のサイン波
                final jump = math.sin(_jump.value * math.pi) * 16;
                // 喜ぶ：2回はねる
                final c = _celebrate.value;
                final hop = _reduceMotion
                    ? 0.0
                    : (math.sin(c * 2 * math.pi).abs() * 12) * (1 - c);
                final sparkleOpacity = c == 0
                    ? 0.0
                    : (c < 0.2 ? c / 0.2 : (1 - c) / 0.8);
                return Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.bottomCenter,
                  children: [
                    Positioned(
                      bottom: jump + hop,
                      child: Transform(
                        alignment: Alignment.bottomCenter,
                        transform: Matrix4.diagonal3Values(scaleX, scaleY, 1),
                        child: child,
                      ),
                    ),
                    if (sparkleOpacity > 0)
                      Positioned(
                        top: 0,
                        child: Opacity(
                          opacity: sparkleOpacity.clamp(0.0, 1.0),
                          child: Text(
                            '✨',
                            key: const Key('pet_sparkle'),
                            style: TextStyle(fontSize: size * 0.18),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
