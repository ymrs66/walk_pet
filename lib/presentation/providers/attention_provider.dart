import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../data/db/dev_sandbox.dart';
import '../../domain/home/attention.dart';
import 'providers.dart';

/// 大事な用件の強調の記録（Ver.2.1 Step 1。報告書 165 §4-6）。
///
/// - 端末の設定に置く（`HintsController` と同じ形。DB の版は変えない）
/// - **光らせる前に**回数を保存する：途中で止まっても、アプリを閉じても、回数は戻らない
/// - 開発用データのときは別の場所に置く（本物の記録を片づけてしまわない）
class AttentionController extends Notifier<Map<String, AttentionRecord>> {
  static const _key = 'attention_v1';
  static const _devKey = 'attention_v1_dev';

  String get _place => DevSandbox.active.value ? _devKey : _key;

  @override
  Map<String, AttentionRecord> build() => AttentionRules.decode(
    ref.watch(sharedPreferencesProvider).getString(_place),
  );

  Future<void> _save(Map<String, AttentionRecord> next) async {
    state = next;
    await ref
        .read(sharedPreferencesProvider)
        .setString(_place, AttentionRules.encode(next));
  }

  /// いま光らせてよいか
  bool canPlay(String key) =>
      AttentionRules.canPlay(state[key], AppClock.now());

  /// 光り始める（1 回と数えて、先に保存する）。光らせてよくなければ false
  Future<bool> begin(String key) async {
    final now = AppClock.now();
    if (!AttentionRules.canPlay(state[key], now)) return false;
    final r = state[key] ?? const AttentionRecord();
    await _save({...state, key: r.started(now)});
    return true;
  }

  /// 押して中を見た（もう光らせない・印も出さない。用件の案内は残る）
  Future<void> confirm(String key) async {
    final r = state[key] ?? const AttentionRecord();
    if (r.seen) return;
    await _save({...state, key: r.confirmed()});
  }

  /// 用が済んだ用件の記録を消す（[active] にない鍵）。増えつづけないように
  Future<void> prune(Set<String> active) async {
    if (state.keys.every(active.contains)) return;
    await _save({
      for (final e in state.entries)
        if (active.contains(e.key)) e.key: e.value,
    });
  }

  /// データの初期化
  Future<void> reset() async {
    state = const {};
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.remove(_key);
    await prefs.remove(_devKey);
  }
}

final attentionProvider =
    NotifierProvider<AttentionController, Map<String, AttentionRecord>>(
      AttentionController.new,
    );
