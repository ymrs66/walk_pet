import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/home/home_events.dart';
import '../../../domain/pets/growth.dart';
import '../../providers/ad_providers.dart';
import '../island/island_events_screen.dart';
import '../island/island_screen.dart';
import 'bond_overlay.dart';
import 'collection_reveal.dart';
import 'evolution_overlay.dart';

/// 上のお知らせカード（島の発見）を出している間（Ver.2.1 Step 1）
final findNoticeShowing = ValueNotifier<bool>(false);

/// お知らせ・演出・広告が重ならないようにする、共通の判定（Ver.2.1 Step 1。報告書 165 §4-6）。
///
/// 順番：進化の演出 → 最高の相棒 → 思い出の品（Ver.2.1） → 歩数のおみやげ → 島のカード → 下の短い文 → 帯の強調。
/// 前のものがある間は、うしろのものを始めない（ここでは「いま重なっているか」だけを答える）
class NoticeGate {
  /// 画面全体をおおうもの（全画面広告・進化・最高の相棒・思い出の品・島の演出・島のおみやげ）
  static List<ValueListenable<bool>> fullScreen(WidgetRef ref) => [
    ref.read(fullScreenAdGateProvider).showing,
    evolutionShowing,
    bondShowing,
    collectionShowing,
    islandRevealShowing,
    islandRewardShowing,
  ];

  static bool fullScreenBusy(WidgetRef ref) =>
      fullScreen(ref).any((b) => b.value);

  /// これから始まる進化の演出があるか（パートナーだけでなく、全員分）
  static bool evolutionWaiting(Iterable<PetGrowth> pets) =>
      HomeEvents.evolutionQueue(pets).isNotEmpty;

  /// これから始まるお祝いの演出（進化・最高の相棒）があるか
  static bool celebrationWaiting(Iterable<PetGrowth> pets) =>
      pets.any((p) => p.evolutionPending || p.bondMaxPending);
}
