import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/audio/audio_catalog.dart';
import '../providers/audio_providers.dart';

/// 設定 → サウンド（Phase 4c）。BGM・効果音を別々にオン・オフと音量。端末に保存する。
Future<void> showSoundSettings(BuildContext context) => showModalBottomSheet(
  context: context,
  showDragHandle: true,
  builder: (_) => const SoundSettingsSheet(),
);

class SoundSettingsSheet extends ConsumerWidget {
  const SoundSettingsSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(audioSettingsProvider);
    final c = ref.read(audioSettingsProvider.notifier);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'サウンド',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              'マナーモード（消音）のときは鳴りません。ほかのアプリの音楽は止めません。',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
            SwitchListTile(
              key: const Key('sound-bgm'),
              contentPadding: EdgeInsets.zero,
              title: const Text('BGM'),
              value: s.bgmOn,
              onChanged: (v) => c.update(s.copyWith(bgmOn: v)),
            ),
            _Volume(
              keyName: 'sound-bgm-volume',
              value: s.bgmVolume,
              enabled: s.bgmOn,
              onChanged: (v) => c.update(s.copyWith(bgmVolume: v)),
            ),
            SwitchListTile(
              key: const Key('sound-se'),
              contentPadding: EdgeInsets.zero,
              title: const Text('効果音'),
              value: s.seOn,
              onChanged: (v) async {
                await c.update(s.copyWith(seOn: v));
                if (v) playSe(ref, SoundEffect.tap);
              },
            ),
            _Volume(
              keyName: 'sound-se-volume',
              value: s.seVolume,
              enabled: s.seOn,
              onChanged: (v) => c.update(s.copyWith(seVolume: v)),
              onChangeEnd: (_) => playSe(ref, SoundEffect.tap),
            ),
          ],
        ),
      ),
    );
  }
}

class _Volume extends StatelessWidget {
  const _Volume({
    required this.keyName,
    required this.value,
    required this.enabled,
    required this.onChanged,
    this.onChangeEnd,
  });
  final String keyName;
  final double value;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(Icons.volume_down, size: 20, color: Colors.grey.shade600),
      Expanded(
        child: Slider(
          key: Key(keyName),
          value: value,
          divisions: 10,
          label: '${(value * 100).round()}%',
          onChanged: enabled ? onChanged : null,
          onChangeEnd: enabled ? onChangeEnd : null,
        ),
      ),
      Icon(Icons.volume_up, size: 20, color: Colors.grey.shade600),
    ],
  );
}
