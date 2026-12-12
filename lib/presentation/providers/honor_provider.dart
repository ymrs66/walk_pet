import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/build_flags.dart';
import '../../data/db/dev_sandbox.dart';
import '../../domain/achievements/achievements.dart';
import 'growth_providers.dart';
import 'providers.dart';

/// えらんだ称号（達成記録の ID）。表示の好みなので、ゲームの DB ではなく端末の設定に置く。
/// 開発用データで動いているときは別のキー（ふだんの設定を変えない）
class HonorController extends Notifier<String?> {
  static const _normalKey = 'selected_honor';
  static const _devKey = 'selected_honor_dev';

  String get _key =>
      BuildFlags.devTools && DevSandbox.active.value ? _devKey : _normalKey;

  @override
  String? build() => ref.watch(sharedPreferencesProvider).getString(_key);

  Future<void> select(String? id) async {
    state = id;
    final prefs = ref.read(sharedPreferencesProvider);
    await (id == null ? prefs.remove(_key) : prefs.setString(_key, id));
  }
}

final honorIdProvider = NotifierProvider<HonorController, String?>(
  HonorController.new,
);

/// いま出す称号。**達成している**ものだけ（データを消したあとなどは出さない）
final honorProvider = Provider<AchievementDef?>((ref) {
  final id = ref.watch(honorIdProvider);
  if (id == null) return null;
  final done = ref.watch(achievementsProvider).any((r) => r.id == id);
  final def = Achievements.byId(id);
  return done && def?.honor != null ? def : null;
});
