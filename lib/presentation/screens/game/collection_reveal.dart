import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/audio/audio_catalog.dart';
import '../../../domain/collection/collection.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/species.dart';
import '../../providers/audio_providers.dart';
import '../../providers/growth_providers.dart';
import '../../providers/providers.dart';
import '../../widgets/collect_art.dart';

/// 思い出の品の演出・まとめのお知らせが出ている間（全画面広告・ほかのお知らせを出さない）
final collectionShowing = ValueNotifier<bool>(false);

/// これから出す演出・お知らせがあるか
bool collectionWaiting(Iterable<CollectRecord> records) =>
    records.any((r) => r.waiting);

/// まだ見せていない思い出の品を見せる（Ver.2.1）。見せおわった物だけ「見た」と保存する
/// （途中で閉じても、残りは次にホームを開いたとき）。
///
/// - 前からの達成分のきねんひん：1 枚にまとめる
/// - はじめて見つけたたからもの：1 つずつ
Future<void> showWaitingCollection(BuildContext context, WidgetRef ref) async {
  if (collectionShowing.value) return;
  final waiting = ref.read(collectionProvider).where((r) => r.waiting).toList();
  if (waiting.isEmpty) return;
  final actions = ref.read(gameActionsProvider);
  final past = [
    for (final r in waiting)
      if (r.source == CollectRecord.retro) r,
  ];
  collectionShowing.value = true;
  try {
    if (past.isNotEmpty) {
      playSe(ref, SoundEffect.reward);
      await showDialog<void>(
        context: context,
        builder: (_) => _PastDialog(
          records: past,
          dreamer: ref
              .read(petsProvider)
              .where((p) => p.form != 'normal' && p.dreamLeft > 0)
              .firstOrNull,
        ),
      );
      await actions.markCollectionSeen([for (final r in past) r.item.key]);
    }
    for (final r in waiting) {
      if (r.source == CollectRecord.retro) continue;
      if (!context.mounted) return;
      playSe(ref, SoundEffect.love);
      await Navigator.of(context).push(
        PageRouteBuilder<void>(
          opaque: false,
          transitionDuration: const Duration(milliseconds: 250),
          pageBuilder: (_, _, _) => _TreasureView(record: r),
          transitionsBuilder: (_, a, _, child) =>
              FadeTransition(opacity: a, child: child),
        ),
      );
      await actions.markCollectionSeen([r.item.key]);
    }
  } finally {
    collectionShowing.value = false;
  }
}

/// アップデートのあとの、まとめのお知らせ（1 回だけ）
class _PastDialog extends StatelessWidget {
  const _PastDialog({required this.records, required this.dreamer});
  final List<CollectRecord> records;
  final PetGrowth? dreamer;

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('past-keepsakes'),
    scrollable: true,
    title: const Text(
      'これまでの 思い出が\nきねんひんに なりました',
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, height: 1.4),
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 10,
          children: [
            for (final r in records)
              SizedBox(
                width: 100,
                child: Column(
                  children: [
                    CollectArt(r.item, size: 60),
                    Text(
                      r.item.lines,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 11.5, height: 1.3),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          [
            '図鑑の「思い出」で いつでも見られるよ。',
            if (dreamer case final p?)
              '\n${p.name}には「ゆめのちから」が 宿ったよ。\n'
                  'いっしょに歩くと、島の探索で\nたからものが 見つかるかも！',
          ].join('\n'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, height: 1.6),
        ),
      ],
    ),
    actions: [
      TextButton(
        key: const Key('past-keepsakes-close'),
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('やったね！'),
      ),
    ],
  );
}

/// はじめて見つけたたからものの演出。タップで閉じる
class _TreasureView extends StatefulWidget {
  const _TreasureView({required this.record});
  final CollectRecord record;

  @override
  State<_TreasureView> createState() => _TreasureViewState();
}

class _TreasureViewState extends State<_TreasureView>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.of(context).disableAnimations) {
        _c.value = 1; // 動きを減らす設定：結果だけ見せる
      } else {
        _c.forward();
      }
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.record;
    final box = MediaQuery.sizeOf(context);
    final size = math.min(box.width * 0.55, box.height * 0.32);
    final form = DreamForm.all.where((f) => f.id == r.form).firstOrNull;
    final art = CollectArt(r.item, size: size);
    return GestureDetector(
      key: const Key('treasure-reveal'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_c.isCompleted) Navigator.of(context).pop();
      },
      child: Material(
        color: const Color(0xFF232A52).withValues(alpha: 0.92),
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value;
            final pop = Curves.easeOutBack.transform((t / 0.45).clamp(0, 1));
            final words = ((t - 0.4) / 0.3).clamp(0.0, 1.0);
            return Stack(
              fit: StackFit.expand,
              children: [
                // またたく星
                for (var i = 0; i < 18; i++)
                  Positioned(
                    left: box.width * ((i * 37 % 100) / 100),
                    top: box.height * ((i * 53 % 100) / 100),
                    child: Opacity(
                      opacity:
                          0.25 +
                          0.55 * math.sin(t * math.pi * 3 + i).abs() * (1 - t) +
                          0.2 * t,
                      child: Text(
                        '✦',
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          fontSize: 10.0 + (i % 4) * 5,
                          color: const Color(0xFFFFE9A8),
                        ),
                      ),
                    ),
                  ),
                SafeArea(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'たからものを 見つけた！',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Color(0xFFFFE9A8),
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 20),
                          Container(
                            width: size * 1.25,
                            height: size * 1.25,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                colors: [
                                  const Color(
                                    0xFFFFF3C4,
                                  ).withValues(alpha: 0.55 * pop.clamp(0, 1)),
                                  const Color(0x00FFF3C4),
                                ],
                              ),
                            ),
                            child: Transform.scale(scale: pop, child: art),
                          ),
                          const SizedBox(height: 16),
                          Opacity(
                            opacity: words,
                            child: Column(
                              children: [
                                Text(
                                  r.item.name,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 25,
                                    fontWeight: FontWeight.w800,
                                    height: 1.4,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  r.item.description,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFFE4E8FF),
                                    fontSize: 15,
                                    height: 1.5,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  [
                                    if (r.petName != null)
                                      '${form?.emoji ?? ''} ${r.petName}が 見つけてきたよ',
                                    '図鑑の「思い出」に のこしたよ',
                                  ].join('\n'),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    height: 1.6,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            'タップしてとじる',
                            style: TextStyle(
                              color: Colors.white.withValues(
                                alpha: t >= 1 ? 0.7 : 0,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
