import 'package:flutter/foundation.dart';

import '../models/daily_reward_state.dart';
import '../models/inventory_item.dart';
import '../models/pet.dart';
import '../models/step_state.dart';
import '../models/streak_state.dart';
import '../repositories/health_repository.dart';
import '../../domain/achievements/achievements.dart';
import '../../domain/collection/collection.dart';
import '../../domain/island/island.dart';
import '../../domain/items/special_items.dart';
import '../../domain/pets/egg_care.dart';
import '../../domain/pets/growth.dart';
import '../../domain/pets/pet_care.dart';
import '../../domain/pets/appetite.dart';
import '../../domain/pets/personality.dart';
import '../../domain/pets/sleep.dart';
import '../../domain/services/ad_policy.dart';
import '../../domain/services/streak_service.dart';

/// 画面に出すゲームの状態（ある時点の DB の内容をまとめて読んだもの）。
///
/// [revision] はデータの版。新しい版の状態だけを画面に反映し、
/// 古い状態で新しい状態を上書きしない（[GameStore] が守る）。
@immutable
class GameSnapshot {
  const GameSnapshot({
    required this.pet,
    required this.lastFedAt,
    required this.inventory,
    required this.rewardState,
    required this.streak,
    required this.totalSteps,
    required this.adRewardsToday,
    required this.revision,
    this.stepsCountedSince,
    this.pets = const [],
    this.discoveries = const {},
    this.island = const IslandState(),
    this.islandFinds = const [],
    this.islandItems = const {},
    this.specialItems = const {},
    this.boosts = const [],
    this.achievements = const [],
    this.collection = const [],
  });

  final Pet pet;
  final DateTime? lastFedAt;
  final List<InventoryItem> inventory;

  /// 今日のおみやげの受け取り状態
  final DailyRewardState rewardState;
  final StreakState streak;

  /// これまでの合計歩数（表示用）
  final int totalSteps;

  /// 今日、動画広告で食材を受け取った回数
  final int adRewardsToday;
  final int revision;

  /// 合計歩数を数え直した日（機種変更・復元、健康データの削除の後）。ふだんは null
  final String? stepsCountedSince;

  /// 一緒に暮らすペット（パートナーが先頭。Phase 2b）。旧データで動くときは空
  final List<PetGrowth> pets;

  /// 図鑑の発見の記録（[DiscoveryKey]）
  final Set<String> discoveries;

  /// あしあと島（Phase 3 簡易版）。旧データで動くときは最初の状態
  final IslandState island;

  /// 島のできごと（直近 7 日と、まだ受け取っていない分。新しい日が先）
  final List<IslandFindRecord> islandFinds;

  /// 持っている探索素材（食材とは別）
  final Map<String, int> islandItems;

  /// 持っている特殊アイテム（Phase 4d。食材・探索素材とは別）
  final Map<String, int> specialItems;

  /// 使用中の効果と、終わったことをまだ知らせていない効果
  final List<ActiveBoost> boosts;

  /// 達成した記録（Phase 4f。達成した順）
  final List<AchievementRecord> achievements;

  /// 手に入れた思い出の品（Ver.2.1。手に入れた順）
  final List<CollectRecord> collection;

  /// パートナーの育成の状態。旧データで動くときは旧 EXP の段階から作る（表示だけ）
  PetGrowth get growth {
    for (final p in pets) {
      if (p.isPartner) return p;
    }
    final m = GrowthRules.fromLegacyStage(pet.stage.name);
    return PetGrowth(
      id: pet.id,
      speciesId: 'sanpodori',
      name: pet.name,
      stage: m.stage,
      branch: m.branch,
      energy: GrowthConfig.of('sanpodori').threshold(m.stage),
      affinity: pet.exp,
      stageSeen: m.stage,
      isPartner: true,
      form: pet.form.name,
      createdAt: '',
      lastFedAt: lastFedAt,
    );
  }

  GameSnapshot withRevision(int revision) => GameSnapshot(
    pet: pet,
    lastFedAt: lastFedAt,
    inventory: inventory,
    rewardState: rewardState,
    streak: streak,
    totalSteps: totalSteps,
    adRewardsToday: adRewardsToday,
    revision: revision,
    stepsCountedSince: stepsCountedSince,
    pets: pets,
    discoveries: discoveries,
    island: island,
    islandFinds: islandFinds,
    islandItems: islandItems,
    specialItems: specialItems,
    boosts: boosts,
    achievements: achievements,
    collection: collection,
  );
}

/// 動画広告の報酬を渡した結果
enum AdGrantResult {
  granted,

  /// 同じ視聴の報酬はもう渡している（SDK の通知が 2 回届いた）
  duplicate,
}

/// 前回の表示から届いたおみやげ（自動で付与した歩数の報酬と連続ボーナス）。
/// 付与と表示は別：表示の途中でアプリを閉じても、もちものには入っている（次回また表示する）。
@immutable
class Souvenirs {
  const Souvenirs({
    this.items = const {},
    this.days = 0,
    this.streakBonuses = 0,
    this.upTo = 0,
  });

  /// 食材の ID → 個数
  final Map<String, int> items;

  /// 歩数の報酬が届いた日数
  final int days;

  /// そのうち連続ボーナスの数（きのみ）
  final int streakBonuses;

  /// 表示済みにする位置（[GameStore.markSouvenirsSeen] に渡す）
  final int upTo;

  bool get isEmpty => items.isEmpty;
}

/// ゲームデータの読み書きの入口（Phase 1b）。
///
/// - [DbGameStore]：SQLite（通常はこちら）。1 つの操作が 1 つのトランザクション。
/// - [LegacyGameStore]：旧データ（SharedPreferences）。移行がまだ成功していないときだけ使う。
///
/// どちらも、書き込みの後に新しい [snapshot] を [onChanged] で知らせる。
abstract class GameStore {
  GameSnapshot get snapshot;

  /// 状態が変わったときに呼ばれる
  void Function(GameSnapshot snapshot)? onChanged;

  /// SQLite で動いているか
  bool get usesDatabase;

  /// 読み直す（日付が変わって「今日」の値が変わったときなど）
  Future<void> reload();

  /// 変身の期限が切れていれば元に戻す。戻したら true。
  /// Ver.2.1：パートナーだけでなく、育てている子・島で暮らす子の全員を見る
  Future<bool> expireFormIfNeeded();

  /// ごはん（食材を 1 つ減らし、ペットが変わる。最後に食べた時刻も記録）
  Future<bool> feed(String foodId);

  /// ごはんを出す（Phase 4o）。おなかいっぱいなら断る（食材は減らない）。
  /// [personality] は開発用の上書き。
  /// [petId]（Ver.2.1）：あげる子。null ならパートナー。指定した子がいない・あげられない子なら
  /// 何も減らさず [FeedResult.unavailable]（ほかの子で代わりにあげない）
  Future<FeedResult> offerFood(
    String foodId, {
    Personality? personality,
    String? petId,
  }) async {
    // 旧データのペットは 1 匹だけ。ほかの子を指定されたら、何も減らさない
    if (petId != null && petId != snapshot.pet.id) {
      return FeedResult.unavailable;
    }
    return await feed(foodId) ? FeedResult.fed : FeedResult.unavailable;
  }

  /// おみやげを受け取る（[stepsDate] の歩数 [steps] が条件を満たし、今日まだ受け取っていない場合）
  Future<bool> claimReward(String foodId, int steps, String stepsDate);

  /// 名前を変える。保存した名前を返す。
  /// [petId]（Ver.2.1）：変える子。null ならパートナー。指定した子がいなければ何も変えず null
  Future<String?> rename(String input, {String? petId});

  /// 取得した**今日の**歩数を記録する（失敗も記録する）。
  ///
  /// [stillValid] は書き込む直前にもう一度確かめる（取得のあいだにアプリが裏へ回った・
  /// タイムゾーンが変わった）。古くなった結果は歩数として保存せず、失敗として残す。
  /// 歩数を確認できたら true。
  Future<bool> recordSteps(
    StepState steps,
    HealthRepository health, {
    bool Function()? stillValid,
  });

  /// 今日の歩数で連続記録を更新し、ボーナスを付与する（1 回だけ）。付与したボーナスを返す
  Future<List<StreakBonus>> updateStreak(int todaySteps, String date);

  /// 歩数のおみやげを自動で付与し、連続記録を数え直す（Phase 1c。同期の最後に呼ぶ）。
  ///
  /// SQLite：台帳の各日（その日に確認できた歩数）で、まだ付与していない分を付与する。
  /// 旧データ：今日の歩数 [todaySteps]（取得できなければ null）で今日の分だけ。
  /// 端末の時刻が戻っている間は何もしない。付与したボーナスを返す。
  Future<List<StreakBonus>> settleWalks({
    required int? todaySteps,
    required String date,
  });

  /// 前回の表示から届いたおみやげ
  Future<Souvenirs> pendingSouvenirs();

  /// おみやげを表示済みにする（[Souvenirs.upTo] まで）
  Future<void> markSouvenirsSeen(int upTo);

  /// 動画広告の報酬。[sessionId] は広告の視聴ごとの ID（同じ視聴の報酬は 1 回だけ）。
  /// 1 日の上限は広告を表示する前に確かめる（見始めた広告は、最後まで見れば渡す）。
  /// 回数は、その視聴を始めた日（`shown` の記録の日付）に数える（日付をまたいで届いた報酬）。
  ///
  /// [foodId] には特殊アイテムの ID も渡せる（Phase 4k。**開発用データだけ**。ほかでは例外）
  Future<AdGrantResult> grantAdReward({
    required String sessionId,
    required String foodId,
    String placement = 'inventory',
  });

  /// 広告の出来事（`shown`・`dismissed`・`failed` など）を記録する。
  /// 同じ [sessionId] の同じ出来事は 1 回だけ。ゲームの状態は変えない（画面は更新しない）。
  Future<void> recordAdEvent({
    String? sessionId,
    required String format,
    required String placement,
    required String event,
  });

  /// 全画面広告の判定に使う履歴（健康データは使わない）
  Future<AdHistoryStats> adHistoryStats();

  /// データのリセット（ペット・もちもの・記録・歩数を初期状態に）
  Future<void> resetGameData();

  /// 健康データ（日別の歩数・累計）だけを削除する
  Future<void> eraseHealthData();

  // --- 新しい育成（Phase 2a・2b）。SQLite のときだけ。旧データで動くときは何もしない ---

  /// 新しい育成が使えるか（旧データで動いているときは false）
  bool get supportsGrowth => false;

  /// おとなの分岐を選ぶ（選べる状態のときだけ。一度選んだら変えない）
  Future<bool> chooseBranch(String petId, String branch) async => false;

  /// 進化の演出を見せた
  Future<void> markEvolutionSeen(String petId) async {}

  /// ふれあい（1 日の上限まで、なかよし度 +1）。増えたら true
  Future<bool> touchPet() async => false;

  /// なでる（Phase 4e）。[petId] が null ならパートナー。ホームと島で同じ回数・機嫌を使う。
  /// [personality] は開発用の上書き
  ///
  /// [shownAsleep]：画面で寝ていた（起こすかどうかの反応になる。Phase 4o）。
  /// [clock]・[rest] は開発用（時間帯・状態の固定）
  Future<PatOutcome?> pat(
    String? petId, {
    Personality? personality,
    bool shownAsleep = false,
    DateTime? clock,
    PetRest? rest,
  }) async => null;

  /// たまごをあたためる（Ver.2.1。1 匹 1 日 1 回。相棒でなくてもよい）
  Future<WarmOutcome> warmEgg(String petId) async => WarmOutcome.unavailable;

  /// 機嫌をもどす（開発用データ）
  Future<void> debugCalmPet(String? petId) async {}

  /// 新しいたまごを迎える（今のパートナーがおとな以上のときだけ）。新しいペットの ID
  Future<String?> adoptEgg(
    String speciesId,
    String name, {
    bool includeCandidates = false,
  }) async => null;

  /// パートナーを替える
  Future<bool> setPartner(String petId) async => false;

  /// 島で自由に暮らしてもらう（Phase 4n）。できたら null、できないときは理由
  Future<PetCareBlock?> sendToIsland(String petId) async =>
      PetCareBlock.notFound;

  /// 島で暮らす子を、育成中のなかまに迎える（パートナーは変えない）
  Future<PetCareBlock?> welcomeBack(String petId) async =>
      PetCareBlock.notFound;

  /// きろく：日ごとの歩数（取得できなかった日は steps = null）
  /// 当日に確認する決まり（Phase 6-5）より前から遊んでいる
  Future<bool> playedBeforeDailyRule() async => false;

  Future<List<StepDayRecord>> stepDays(String from, String to) async =>
      const [];

  /// 島で新しく開いたエリアの演出を見せた
  Future<void> markIslandSeen() async {}

  /// 発見のお知らせを画面に出した（Phase 6-3d。受け取りの状態は変えない）。[finds] は（日付, 回）
  Future<void> markFindsNotified({
    Iterable<(String, int)> finds = const [],
    Iterable<String> areas = const [],
  }) async {}

  /// 「最高の相棒」の演出を見せた（Phase 6-3c）
  Future<void> markBondMaxSeen(List<String> petIds) async {}

  /// 島のできごとをまとめて受け取る（受け取る物がなければ空）
  Future<IslandClaim> claimIslandFinds() async => const IslandClaim();

  /// 探索素材を使う（たべもの・おくりもの）。使えなければ null
  Future<IslandUseResult?> useIslandItem(String itemId, String petId) async =>
      null;

  /// 特殊アイテムを使う（Phase 4d）。[stepsConfirmed]：直前の同期で今日の歩数を確認できた
  Future<ItemUseResult> useSpecialItem(
    String itemId, {
    required bool stepsConfirmed,
  }) async => const ItemUseResult(ItemUseStatus.none);

  /// 終わった効果を知らせた
  Future<void> markBoostEndsSeen() async {}

  /// 達成記録のお知らせを見た（Phase 4f）
  Future<void> markAchievementsSeen() async {}

  /// 思い出の品の演出・お知らせを見せた（Ver.2.1）。[keys] は `CollectItem.key`
  Future<void> markCollectionSeen(Iterable<String> keys) async {}

  /// 達成記録を消す（開発用データ。すぐにいまのデータで認定し直す）
  Future<void> debugResetAchievements() async {}

  /// いちばん長い連続記録を変える（長期の達成記録の確認用。いまの連続日数は変えない）
  Future<void> debugSetBestStreak(int days) async {}

  /// 満腹度を決める（開発用データ。[petId] が null ならパートナー）
  Future<void> debugSetSatiety(int value, {String? petId}) async {}

  /// 目をさまして、しばらく起きている（ごほうび・おみやげを受け取ったとき。Phase 4o）
  Future<void> wakePet(String petId) async {}

  /// 起きていた記録・満腹の記録を消す（開発用データ。すぐに眠れる状態にする）
  Future<void> debugRest() async {}

  /// 時間がたったことにする（開発用データ。全員の食事・満腹度の時刻を [d] だけ前にずらす）
  Future<void> debugPassTime(Duration d) async {}

  /// 特殊アイテムを足す（開発用データ）
  Future<void> debugAddSpecialItem(String id, int n) async {}

  /// 実際に歩いた扱いの仮想の歩数（開発用データ。健康データには書かない）。ブースト・探索ポイントの確認用
  Future<void> debugWalk(int steps) async {}

  /// 使用中の効果をすべて終わらせる（開発用データ）
  Future<void> debugEndBoosts() async {}

  /// 島の住人をなでる（1 日の上限まで、なかよし度 +1）。増えたら true
  Future<bool> touchResident(String petId) async => false;

  /// 島：直近 [days] 日に [steps] 歩ずつ歩いたことにして探索の結果を作る（健康データには書かない）。
  /// 今のエリア・住人を使う。[events] なら交流が必ず起きる。[gifts] なら特別な発見が必ず起きる・
  /// [always] なら素材が必ず見つかる
  Future<int> debugExploreDays(
    int days,
    int steps, {
    bool events = false,
    bool gifts = false,
    bool always = false,
  }) async => 0;
  Future<void> debugAddIslandItem(String id, int n) async {}
  Future<void> debugClearIslandFinds() async {}

  /// 島：住人を足す（おとな、パートナーは替えない）
  Future<void> debugAddResident(String speciesId) async {}

  // --- デバッグ用（開発用データでだけ使う） ---
  Future<void> debugAddEnergy(int amount) async {}

  /// 島：探索ポイントを足す（届いたエリアは開く。演出はまだ）
  Future<void> debugAddIslandPoints(int n) async {}

  /// 島：エリアを開く（[areaId] が null ならぜんぶ）／最初の状態に戻す
  Future<void> debugUnlockArea(String? areaId) async {}
  Future<void> debugResetIsland() async {}
  Future<void> debugSetGrowth(GrowthStage stage, String? branch) async {}
  Future<void> debugSetAffinity(int affinity) async {}
  Future<void> debugSetSpecies(String speciesId) async {}

  // --- デバッグ用 ---
  Future<void> debugAddExp(int amount);
  Future<void> debugAddFood(String foodId);
  Future<void> debugSetForm(PetForm form);
  Future<void> debugClearForm();
  Future<void> debugResetTodayRewards();
}

/// きろくの 1 日分
@immutable
class StepDayRecord {
  const StepDayRecord({
    required this.date,
    required this.steps,
    required this.maxSteps,
    required this.status,
    this.rested = false,
  });

  /// その日のうちに開かなかった日の [status]
  static const unopened = 'unopened';

  final String date;

  /// null = 取得できなかった（0 歩ではない）
  final int? steps;
  final int maxSteps;

  /// open / failed / no_data / frozen（前の版で確定した日）/ [unopened]
  final String status;

  /// おやすみ券で連続記録を守った日
  final bool rested;

  bool get isUnopened => status == unopened;

  /// 歩数がわかっている（取得できなかった日・記録のない日は false）
  bool get known => steps != null && status != 'no_data';
}
