import 'dart:async';

import 'package:flutter/material.dart';
import '../../core/pet_stage_config.dart';
import '../../data/models/pet.dart';
import 'home_screen.dart';

/// タイトル画面
///
/// - はじめての起動（案内を見た直後）：これまでどおり START を押してホームへ
/// - 2回目以降の起動：少しだけタイトルを見せて、自動でホームへ（タップですぐ進む）。手順12
class TitleScreen extends StatefulWidget {
  /// 自動でホームへ進むか（2回目以降の起動）
  final bool autoAdvance;

  const TitleScreen({super.key, this.autoAdvance = false});

  /// 自動でホームへ進むまでの時間
  static const autoAdvanceDelay = Duration(milliseconds: 900);

  @override
  State<TitleScreen> createState() => _TitleScreenState();
}

class _TitleScreenState extends State<TitleScreen> {
  Timer? _timer;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    if (widget.autoAdvance) {
      _timer = Timer(TitleScreen.autoAdvanceDelay, _goHome);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _goHome() {
    if (_left || !mounted) return;
    _left = true;
    _timer?.cancel();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const HomeScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.autoAdvance ? _goHome : null,
      child: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final config = PetStageConfig.forStage(PetStage.stage1);

    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFFE8F5E9),
              Color(0xFFFAFFF5),
              Color(0xFFFFF8E1),
            ],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: constraints.maxHeight,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // 上部余白
                          const SizedBox(height: 80),

                          // ペット絵文字
                          Text(config.emoji,
                              style: const TextStyle(fontSize: 80)),
                          const SizedBox(height: 16),

                          // タイトル
                          Text(
                            'あるくペット',
                            style: TextStyle(
                              fontSize: 36,
                              fontWeight: FontWeight.bold,
                              color: Colors.green.shade800,
                              letterSpacing: 4,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'おさんぽで育てよう',
                            style: TextStyle(
                              fontSize: 15,
                              color: Colors.green.shade600,
                              fontStyle: FontStyle.italic,
                            ),
                          ),

                          // 中間余白
                          const SizedBox(height: 80),

                          // STARTボタン
                          SizedBox(
                            width: 200,
                            height: 52,
                            child: ElevatedButton(
                              onPressed: _goHome,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.green.shade600,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(26),
                                ),
                                elevation: 4,
                              ),
                              child: const Text(
                                'START',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 6,
                                ),
                              ),
                            ),
                          ),

                          // 下部余白
                          const SizedBox(height: 80),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
