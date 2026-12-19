import 'package:flutter/material.dart';

/// 保存データを読み込めなかったときの画面（Phase 1b、報告書63 M1）。
///
/// - 自動で古いデータに戻したり、初期値で上書きしたりはしない。
/// - 「もう一度読み込む」：同じデータでやり直す。
/// - 「移行した時点のデータで再開する」：利用者が確認した場合だけ。今のデータは消さずに残す。
class RecoveryScreen extends StatefulWidget {
  const RecoveryScreen({
    super.key,
    required this.onRetry,
    this.onRestartFromLegacy,
    this.hasLegacyData = true,
  });

  final Future<void> Function() onRetry;

  /// null なら「移行した時点のデータで再開する」を出さない
  final Future<void> Function()? onRestartFromLegacy;

  /// 移行した時点のデータが残っているか。なければ、新しいたまごから始めることをはっきり書く
  final bool hasLegacyData;

  @override
  State<RecoveryScreen> createState() => _RecoveryScreenState();
}

class _RecoveryScreenState extends State<RecoveryScreen> {
  bool _busy = false;

  String get _restartLabel =>
      widget.hasLegacyData ? '移行した時点のデータで再開する' : '新しいたまごから始める';

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmRestart() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true, // 大きい文字でも、最後まで読める
        title: Text(
          widget.hasLegacyData ? '移行した時点のデータで再開しますか？' : '新しいたまごから始めますか？',
        ),
        content: Text(
          widget.hasLegacyData
              ? 'このバージョンに更新したときのデータ（ペット・もちもの・連続記録）で再開します。\n'
                    '更新した後に増えたEXPや食材は戻りません。合計歩数は今日から数え直します。\n\n'
                    '今のデータは消さずに端末に残します。'
              : 'ペット・もちもの・記録は、はじめの状態になります。\n\n今のデータは消さずに端末に残します。',
          style: const TextStyle(fontSize: 14, height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(widget.hasLegacyData ? '再開する' : '始める'),
          ),
        ],
      ),
    );
    if (ok == true) await _run(widget.onRestartFromLegacy!);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '🐣',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 56),
              ),
              const SizedBox(height: 16),
              const Text(
                'データを読み込めませんでした',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              const Text(
                'ペットのデータは消えていません。\n'
                'アプリをいったん終了して開き直すか、「もう一度読み込む」を押してください。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, height: 1.6),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _busy ? null : () => _run(widget.onRetry),
                child: const Text('もう一度読み込む'),
              ),
              if (widget.onRestartFromLegacy != null) ...[
                const SizedBox(height: 12),
                TextButton(
                  onPressed: _busy ? null : _confirmRestart,
                  child: Text(_restartLabel),
                ),
              ],
              if (_busy) ...[
                const SizedBox(height: 16),
                const Center(child: CircularProgressIndicator()),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
