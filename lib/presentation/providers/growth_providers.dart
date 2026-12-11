import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/build_flags.dart';
import '../../data/db/dev_sandbox.dart';
import '../../domain/achievements/achievements.dart';
import '../../domain/island/island.dart';
import '../../domain/items/special_items.dart';
import '../../domain/pets/growth.dart';
import '../../domain/pets/pet_assets.dart';
import '../widgets/pet2/day_background.dart';
import 'providers.dart';

/// パートナーの育成の状態（Phase 2a）
final growthProvider = Provider<PetGrowth>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.growth)),
);

/// 一緒に暮らすペット（パートナーが先頭）
final petsProvider = Provider<List<PetGrowth>>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.pets)),
);

/// 図鑑の発見の記録
final discoveriesProvider = Provider<Set<String>>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.discoveries)),
);

/// あしあと島（Phase 3 簡易版）
final islandProvider = Provider<IslandState>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.island)),
);

/// 島のできごと（直近 7 日と、まだ受け取っていない分）
final islandFindsProvider = Provider<List<IslandFindRecord>>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.islandFinds)),
);

/// 持っている探索素材
final islandItemsProvider = Provider<Map<String, int>>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.islandItems)),
);

/// 持っている特殊アイテム（Phase 4d）
final specialItemsProvider = Provider<Map<String, int>>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.specialItems)),
);

/// 使用中の効果（と、終わったことをまだ知らせていない効果）
final boostsProvider = Provider<List<ActiveBoost>>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.boosts)),
);

/// 達成した記録（Phase 4f）
final achievementsProvider = Provider<List<AchievementRecord>>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.achievements)),
);

/// 達成の判定に使う、いまのデータ（進み具合の表示用。認定は DB の書き込みのときに行う）
final achievementFactsProvider = Provider<AchievementFacts>(
  (ref) => AchievementFacts(
    discoveries: ref.watch(discoveriesProvider),
    pets: [
      for (final p in ref.watch(petsProvider))
        PetFact(
          speciesId: p.speciesId,
          stage: p.stage,
          affinity: p.affinity,
          isPartner: p.isPartner,
        ),
    ],
    unlockedAreas: ref.watch(islandProvider).unlocked,
    bestStreak: ref.watch(streakProvider).bestStreak,
  ),
);

/// 新しい育成が使えるか（旧データで動いているときは false）
final growthSupportedProvider = Provider<bool>(
  (ref) => ref.watch(gameStoreProvider).supportsGrowth,
);

/// 開発用の機能（デバッグビルドと内部テスト版だけ。本番ビルドでは使えない）
class DevTools {
  static bool get enabled => BuildFlags.devTools;

  /// 公開前の種族（開発中のみの 8 種族）も出すか。
  /// デバッグビルドは従来どおり常に。内部テスト版は開発用データで動いているときだけ
  /// （ふだんの育成データには公開する 3 種族だけ）
  static bool get showCandidates =>
      kDebugMode || (BuildFlags.internalTest && DevSandbox.active.value);
}

/// 開発用：旧ホームで表示する（比較用。デバッグビルドだけ）
final useOldHomeProvider = StateProvider<bool>((ref) => false);

/// 開発用：時間帯を固定する（null = 端末の時刻）
final dayPhaseOverrideProvider = StateProvider<DayPhase?>((ref) => null);

/// 開発用：表情を固定する（null = ふだんの表情）
final expressionOverrideProvider = StateProvider<PetExpression?>((ref) => null);

/// ペットの大よろこび（Phase 4）：食材・おみやげをもらったときに、ホームのペットが喜ぶ。
/// [seq] が変わるたびに 1 回。ホームが前面にないとき（もちもの・島）は、ホームに戻ったときに 1 回
class PetJoy {
  const PetJoy(this.seq, this.line);
  final int seq;

  /// 吹き出しのひとこと
  final String line;
}

final petJoyProvider = StateProvider<PetJoy?>((ref) => null);

/// ペットを喜ばせる（どの画面からでも）
void cheerPet(StateController<PetJoy?> joy, String line) =>
    joy.update((j) => PetJoy((j?.seq ?? 0) + 1, line));
