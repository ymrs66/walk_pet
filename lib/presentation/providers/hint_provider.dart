import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

/// 見おわった「はじめてのヒント」の ID（Phase 4l）。
/// 遊びの記録ではないので、ゲームの DB ではなく端末の設定に置く
class HintsController extends Notifier<Set<String>> {
  static const _key = 'hints_seen';

  @override
  Set<String> build() =>
      (ref.watch(sharedPreferencesProvider).getStringList(_key) ?? const [])
          .toSet();

  Future<void> markSeen(String id) async {
    if (state.contains(id)) return;
    state = {...state, id};
    await ref
        .read(sharedPreferencesProvider)
        .setStringList(_key, state.toList());
  }

  /// もう一度出す（データの初期化・開発メニュー）
  Future<void> reset() async {
    state = const {};
    await ref.read(sharedPreferencesProvider).remove(_key);
  }
}

final hintsProvider = NotifierProvider<HintsController, Set<String>>(
  HintsController.new,
);
