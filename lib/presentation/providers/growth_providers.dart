import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/config/build_flags.dart';
import '../../data/db/dev_sandbox.dart';
import '../../domain/achievements/achievements.dart';
import '../../domain/collection/collection.dart';
import '../../domain/island/island.dart';
import '../../domain/items/special_items.dart';
import '../../domain/pets/growth.dart';
import '../../domain/pets/mood.dart';
import '../../domain/pets/pet_assets.dart';
import '../../domain/pets/satiety.dart';
import '../../domain/pets/sleep.dart';
import '../../domain/pets/species.dart';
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

/// ホームで見ている子の ID（Ver.2.1。報告書 165 §3）。null ならパートナー（おさんぽ相棒）。
///
/// 歩数が入る子（パートナー＝おさんぽ相棒）とは別に持つ。**保存しない**：アプリを起動しなおすと
/// おさんぽ相棒に戻る。タブの移動・裏へ回っただけなら、そのまま。
/// 書き換えるのは、ホームの切り替え（スワイプ・ミニアイコン・帯）と、相棒が替わったとき（null に戻す）
final viewedPetIdProvider = StateProvider<String?>((ref) => null);

/// ホームで切り替えられる子：育てている子（島で自由に暮らす子は入れない）を、**迎えた順で固定**。
/// 相棒を替えても順番は動かない（報告書 165 §2-1）
final switchablePetsProvider = Provider<List<PetGrowth>>((ref) {
  final raising = ref.watch(petsProvider).where((p) => !p.isFree);
  return [...raising]..sort((a, b) {
    final c = a.createdAt.compareTo(b.createdAt);
    return c != 0 ? c : a.id.compareTo(b.id);
  });
});

/// ホームで見ている子。指定した子がいない・島で自由に暮らしている子なら、パートナー
final homePetProvider = Provider<PetGrowth>((ref) {
  final pets = ref.watch(petsProvider);
  final PetGrowth partner =
      pets.where((p) => p.isPartner).firstOrNull ?? ref.watch(growthProvider);
  final id = ref.watch(viewedPetIdProvider);
  if (id == null || id == partner.id) return partner;
  for (final p in pets) {
    if (p.id == id && !p.isFree) return p;
  }
  return partner;
});

/// ID でペットを探す（いなければ null。ほかの子で代わりにしない）
PetGrowth? petById(Iterable<PetGrowth> pets, String id) {
  for (final p in pets) {
    if (p.id == id) return p;
  }
  return null;
}

/// 図鑑の発見の記録
final discoveriesProvider = Provider<Set<String>>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.discoveries)),
);

/// あしあと島（Phase 3 簡易版）
final islandProvider = Provider<IslandState>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.island)),
);

/// 「しま」タブの点（Ver.2.1 Step 4）：開いたけれど まだ見ていないエリア、または
/// 受け取っていないおみやげがあるとき。**保存はしない**（いまのデータから決まり、見る・受け取ると消える）。
/// 点だけで、場所や物の名前は出さない。光らせない（光るのはホームの用件 1 つだけ）
final islandTabDotProvider = Provider<bool>((ref) {
  if (!ref.watch(growthSupportedProvider)) return false;
  final unseen = ref.watch(islandProvider.select((s) => s.unseen.isNotEmpty));
  final finds = ref.watch(
    islandFindsProvider.select((l) => l.any((f) => f.claimable)),
  );
  return unseen || finds;
});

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

/// 手に入れた思い出の品（Ver.2.1。たからもの・きねんひん）
final collectionProvider = Provider<List<CollectRecord>>(
  (ref) => ref.watch(gameStateProvider.select((s) => s.collection)),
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
          stars: p.stars,
        ),
    ],
    unlockedAreas: ref.watch(islandProvider).unlocked,
    bestStreak: ref.watch(streakProvider).bestStreak,
    speciesPool: {
      // DB の認定（DbGameStore.devData）と同じ決め方：公開前の種族は開発用データだけ
      for (final s in SpeciesCatalog.available(
        includeCandidates:
            BuildFlags.devTools &&
            DevSandbox.active.value &&
            !ref.watch(hideDevMarksProvider),
      ))
        s.id,
    },
  ),
);

/// 新しい育成が使えるか（旧データで動いているときは false）
final growthSupportedProvider = Provider<bool>(
  (ref) => ref.watch(gameStoreProvider).supportsGrowth,
);

/// いま出す達成（公開する種族の数に合わないものは出さない。達成ずみは必ず出す）
final shownAchievementsProvider = Provider<List<AchievementDef>>(
  (ref) => Achievements.shown(ref.watch(achievementFactsProvider), {
    for (final r in ref.watch(achievementsProvider)) r.id,
  }),
);

/// 開発用の機能（デバッグビルドと内部テスト版だけ。本番ビルドでは使えない）
class DevTools {
  static bool get enabled => BuildFlags.devTools;

  /// 公開前の種族（開発中のみの 8 種族）も出すか。**開発用データで動いているときだけ**。
  /// ふだんのデータでは、デバッグビルド・内部テスト版でも公開する 3 種族だけ
  /// （図鑑の数・影絵・たまご選び・島のヒントのどれにも出さない。本番ビルドと同じ）
  static bool get showCandidates => enabled && DevSandbox.active.value;
}

/// 開発用：図鑑・プロフィールで未発見も見せるスイッチ（[revealAllProvider] を通して使う）
final revealSwitchProvider = StateProvider<bool>((ref) => false);

/// 未発見も見せるか。**開発用データのときだけ**（内部テスト版のふだんのデータ・本番ビルドでは
/// スイッチの値に関係なく、いつも false。Phase 4n）
final revealAllProvider = Provider<bool>(
  (ref) =>
      BuildFlags.devTools &&
      DevSandbox.active.value &&
      ref.watch(revealSwitchProvider),
);

/// 開発用：ストアの画面を撮る間、ホームの「開発メニュー」と「開発用データ」の印をかくし、
/// 目標と図鑑の数も、公開する種族だけの数にする（表示だけ）。
/// 保存しない（アプリを終わらせて開き直すと、また出る）。本番ビルドには、もともと印がない
final hideDevMarksProvider = StateProvider<bool>((ref) => false);

/// 開発用：旧ホームで表示する（比較用。デバッグビルドだけ）
final useOldHomeProvider = StateProvider<bool>((ref) => false);

/// 開発用：時間帯を固定する（null = 端末の時刻）
final dayPhaseOverrideProvider = StateProvider<DayPhase?>((ref) => null);

/// 開発用：表情を固定する（null = ふだんの表情）
final expressionOverrideProvider = StateProvider<PetExpression?>((ref) => null);

/// 開発用：機嫌を固定する（null = 自動。開発用データのときだけ効く）
final moodOverrideProvider = StateProvider<PetMood?>((ref) => null);

/// ペットのいまの状態（Phase 4m）：満腹度と機嫌
typedef PetStatus = ({int satiety, PetMood mood, PetRest rest});

/// 開発用：睡眠の状態を固定する（null = 自動。開発用データのときだけ効く・保存しない）
final restOverrideProvider = StateProvider<PetRest?>((ref) => null);

/// 眠る時間帯を決める時刻。開発メニューで時間帯を固定したときは、その時間帯のまん中あたり
DateTime sleepClock(DateTime now, DayPhase? fixed) => fixed == null
    ? now
    : DateTime(now.year, now.month, now.day, switch (fixed) {
        DayPhase.morning => 9,
        DayPhase.day => 11,
        DayPhase.evening => 18,
        DayPhase.night => 23,
      });

/// 時間がたった分を数えなおす合図。**専用のタイマーは持たない**：前面に戻った・自発的なふるまい・
/// ステータスを開いたときに進める
final petStatusTickProvider = StateProvider<int>((ref) => 0);

void refreshPetStatus(WidgetRef ref) =>
    ref.read(petStatusTickProvider.notifier).state++;

/// 個体ごとの状態（保存しない。見るときに計算する）
final petStatusProvider = Provider.autoDispose.family<PetStatus, String>((
  ref,
  id,
) {
  ref.watch(petStatusTickProvider);
  PetGrowth? found;
  for (final p in ref.watch(petsProvider)) {
    if (p.id == id) found = p;
  }
  final pet = found ?? ref.watch<PetGrowth>(growthProvider);
  final now = AppClock.now();
  final dev = BuildFlags.devTools && DevSandbox.active.value;
  final forced = ref.watch(moodOverrideProvider);
  final personality = dev ? ref.watch(devPersonalityProvider) : null;
  final fixedRest = dev && pet.isPartner && pet.stage != GrowthStage.egg
      ? ref.watch(restOverrideProvider)
      : null;
  final rest =
      fixedRest ??
      SleepRules.of(
        pet,
        now,
        clock: sleepClock(now, ref.watch(dayPhaseOverrideProvider)),
        personality: personality,
      );
  return (
    satiety: Satiety.now(pet, now),
    rest: rest,
    mood: dev && forced != null
        ? forced
        : MoodRules.of(pet, now, rest: rest, personality: personality),
  );
});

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
