import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/help/help_topics.dart';
import '../../providers/hint_provider.dart';

/// 説明の本文（ヘルプ画面・ダイアログで共用）
class HelpTopicBody extends StatelessWidget {
  const HelpTopicBody({super.key, required this.topic});
  final HelpTopic topic;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(topic.lead, style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      for (final p in topic.points)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text('・$p', style: const TextStyle(height: 1.5)),
        ),
    ],
  );
}

/// 説明を 1 つだけ出す。[footer]：その画面だけの情報（持っている枚数など）
Future<void> showHelpTopic(
  BuildContext context,
  HelpTopic topic, {
  String? footer,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    scrollable: true,
    title: Row(
      children: [
        Text(topic.emoji, style: const TextStyle(fontSize: 26)),
        const SizedBox(width: 8),
        Expanded(child: Text(topic.title)),
      ],
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HelpTopicBody(topic: topic),
        if (footer != null) ...[
          const SizedBox(height: 8),
          Text(footer, style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('わかった'),
      ),
    ],
  ),
);

/// はじめてのヒント。画面の中に小さく出すだけで、操作は止めない。
/// 「わかった」を押したら、もう出さない。タップするとくわしい説明
class FirstHint extends ConsumerWidget {
  const FirstHint({super.key, required this.topic});
  final HelpTopic topic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hint = topic.hint;
    if (hint == null || ref.watch(hintsProvider).contains(topic.id)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: Key('hint-${topic.id}'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => showHelpTopic(context, topic),
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Row(
              children: [
                const Text('💡', style: TextStyle(fontSize: 18)),
                const SizedBox(width: 8),
                Expanded(
                  child: Padding(
                    // 3 行になっても、ふちに付かないように（2 行までは高さが変わらない）
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(hint, style: const TextStyle(fontSize: 12)),
                  ),
                ),
                TextButton(
                  key: Key('hint-ok-${topic.id}'),
                  onPressed: () =>
                      ref.read(hintsProvider.notifier).markSeen(topic.id),
                  child: const Text('わかった'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
