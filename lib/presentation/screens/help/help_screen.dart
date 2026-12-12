import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../domain/help/help_topics.dart';
import 'help_widgets.dart';

void openHelp(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const HelpScreen()));

/// 遊び方・ヘルプ（Phase 4l）。設定からいつでも開ける
class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('遊び方・ヘルプ')),
    body: SafeArea(
      child: ListView(
        key: const Key('help-list'),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          for (final t in HelpTopics.all(
            isIOS: defaultTargetPlatform == TargetPlatform.iOS,
          ))
            Card(
              elevation: 0,
              color: Colors.white,
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                key: Key('help-${t.id}'),
                shape: const Border(),
                leading: Text(t.emoji, style: const TextStyle(fontSize: 24)),
                title: Text(
                  t.title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [HelpTopicBody(topic: t)],
              ),
            ),
        ],
      ),
    ),
  );
}
