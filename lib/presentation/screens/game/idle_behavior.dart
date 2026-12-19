import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/models/food.dart';
import '../../../domain/island/island.dart';
import '../../../domain/pets/bond.dart';
import '../../../domain/pets/food_taste.dart';
import '../../../domain/pets/growth.dart';
import '../../../domain/pets/idle_talk.dart';
import '../../../domain/pets/mood.dart';
import '../../../domain/pets/personality.dart';
import '../../widgets/pet2/day_background.dart';

/// 自発的なふるまいのタイマー（Phase 4g）。
///
/// - 1 回ずつの [Timer] だけ（周期タイマー・常時のアニメーションは使わない）
/// - [stop] でタイマーを止める（ホームが見えない・バックグラウンド・画面の破棄）
/// - その時になって [canRun] が false（ダイアログ・進化・広告・操作の直後）なら、
///   何もせず [retry] 後にもう一度確かめる
class IdleScheduler {
  IdleScheduler({
    required this.canRun,
    required this.onBeat,
    required this.gap,
    Duration Function()? retry,
  }) : _retry = retry ?? (() => IdleRules.retry);

  final bool Function() canRun;
  final void Function() onBeat;

  /// つぎまでの間隔
  final Duration Function() gap;
  final Duration Function() _retry;

  Timer? _timer;
  bool _running = false;

  bool get running => _running;

  /// タイマーが動いているか（確認用）
  bool get pending => _timer?.isActive ?? false;

  void start() {
    if (_running) return;
    _running = true;
    _schedule(gap());
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
  }

  /// 間隔を最初から数えなおす（ユーザーが操作した）
  void restart() {
    if (_running) _schedule(gap());
  }

  /// 少しあとに確かめる（おでむかえ・開発メニュー）
  void soon(Duration d) {
    if (_running) _schedule(d);
  }

  void _schedule(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, _fire);
  }

  void _fire() {
    _timer = null;
    if (!_running) return;
    if (canRun()) {
      onBeat();
      if (_running) _schedule(gap());
    } else {
      _schedule(_retry());
    }
  }
}

/// いまのデータから、ふるまいの状況を作る。
///
/// - 住人は、いまいる子だけ（このペットは入れない）
/// - 探索の話は、**受け取った**結果だけ（まだ受け取っていない素材の話はしない）。[finds] は新しい順
/// - まだ開いていないエリアは、あるかどうかだけ（名前は渡さない）
/// - [personality]：開発用の性格の上書き（開発用データのときだけ。ふだんは null）
IdleContext idleContextFrom({
  required PetGrowth pet,
  required List<PetGrowth> pets,
  required List<IslandFindRecord> finds,
  required IslandState island,
  required DayPhase phase,
  required bool sleeping,
  bool hungry = false,
  bool drowsy = false,
  Duration? away,
  PetMood mood = PetMood.normal,
  Personality? personality,
  Map<String, int> islandItems = const {},
}) {
  final fav = FoodTastes.favorite(pet.speciesId);
  return IdleContext(
    speciesId: pet.speciesId,
    personality: personality ?? Personalities.of(pet.speciesId),
    closeness: Closeness.of(pet.affinity),
    time: IdleTime.values[phase.index],
    egg: pet.stage == GrowthStage.egg,
    sleeping: sleeping,
    hungry: hungry,
    drowsy: drowsy,
    favoriteFood: fav == null ? null : findFoodById(fav)?.name,
    residents: [
      for (final p in pets)
        if (p.id != pet.id)
          IdleResident(name: p.name, egg: p.stage == GrowthStage.egg),
    ],
    finds: [
      for (final f in finds)
        if (f.claimed && IslandCatalog.materialOrNull(f.materialId) != null)
          IdleFind(
            materialName: IslandCatalog.material(f.materialId).name,
            areaName: IslandCatalog.area(f.areaId).name,
            finderName: f.petName,
            byMe: f.petId == pet.id,
          ),
    ],
    hasUnexplored: island.next != null,
    // つぎのお楽しみ（Phase 6-3e）：もうすぐのときだけ話す。エリアの名前は渡さない
    nearArea: island.next != null && island.points >= island.next!.points * 0.8,
    nearGrowth:
        !pet.branchPending &&
        pet.stage.index < GrowthStage.adult.index &&
        pet.energy >= pet.nextThreshold() * 0.85,
    snack: [
      for (final m in IslandCatalog.materials)
        if (m.use == MaterialUse.food && (islandItems[m.id] ?? 0) > 0) m.name,
    ].firstOrNull,
    bestPartner: BondLevel.of(pet.affinity).index >= BondLevel.bestFriend.index,
    away: away,
    mood: mood,
  );
}

/// 前にホームを見た時刻（おでむかえ用）。ゲームの保存データとは別の端末の設定に置く。
/// 開発用データで動いているときは別のキー（ふだんの記録を変えない）
class HomePresence {
  HomePresence(this._prefs, {required this.dev});
  final SharedPreferences _prefs;
  final bool dev;

  String get _key => dev ? 'home_last_seen_at_dev' : 'home_last_seen_at';

  /// 前に見てからの時間（はじめてなら null）。読んだあと、いまの時刻を残す
  Duration? arrive(DateTime now) {
    final last = DateTime.tryParse(_prefs.getString(_key) ?? '');
    leave(now);
    if (last == null) return null;
    final d = now.difference(last);
    return d.isNegative ? null : d;
  }

  /// ホームを離れた（バックグラウンド・画面の破棄）
  void leave(DateTime now) => _prefs.setString(_key, now.toIso8601String());
}

/// 開発メニューからの「すぐにふるまう」（[topic] が null ならおまかせ）
class IdleDevRequest {
  const IdleDevRequest(this.seq, this.topic);
  final int seq;
  final IdleTopic? topic;
}

final idleDevRequestProvider = StateProvider<IdleDevRequest?>((ref) => null);

/// 開発用：間隔を短くする（5〜10 秒）
final idleFastProvider = StateProvider<bool>((ref) => false);

/// 開発用：最後のふるまい（確認用）
final idleLastBeatProvider = StateProvider<IdleBeat?>((ref) => null);
