import 'package:flutter/foundation.dart';

import '../pets/growth.dart';
import '../pets/pet_care.dart';

/// ホームで知らせる「大事な用件」の種類（Ver.2.1 Step 1。報告書 165 §4・§5）。
///
/// いまは成長先の選択だけ。仲間・エリア・どうぐ・機能の解放などは、ここに種類を足し、
/// [HomeEvents] に「条件」を 1 つ書き足す（Step 4）。**保存はしない**：
/// 用件があるかどうかは、毎回いまのデータから決める（用が済めば、自然に消える）
enum HomeEventKind {
  /// こどもが、おとなの姿を選べるようになった
  branch('branch'),

  /// 新しいたまごを迎えられる（Ver.2.1 Step 4。報告書 171 §2・172）
  egg('egg'),

  /// おさんぽ相棒ではないたまごが、もうすぐかえる（Ver.2.1。報告書 174 §7-4）
  hatch('hatch');

  const HomeEventKind(this.prefix);

  /// 強調の記録の鍵の頭（保存するので、公開したあとは変えない）
  final String prefix;
}

/// 大事な用件 1 つ分
@immutable
class HomeEvent {
  const HomeEvent({
    required this.kind,
    required this.key,
    this.petId,
    this.petName,
  });

  final HomeEventKind kind;

  /// 強調の回数・確認ずみを覚えるための鍵（例 `branch:<ペットID>:adult`）。
  /// 同じ子でも、次の段階の用件は別の鍵になる
  final String key;

  /// どの子の用件か（ペットに関係しない用件は null）
  final String? petId;
  final String? petName;

  @override
  bool operator ==(Object other) => other is HomeEvent && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

class HomeEvents {
  /// 成長先を選べる子の用件。並びは迎えた順（作成日時、同じなら ID）で固定し、
  /// パートナーを替えても動かない
  static List<HomeEvent> branchReady(Iterable<PetGrowth> pets) => [
    for (final p in byAdoption(pets))
      if (p.branchPending)
        HomeEvent(
          kind: HomeEventKind.branch,
          key: branchKey(p.id),
          petId: p.id,
          petName: p.name,
        ),
  ];

  static String branchKey(String petId) =>
      '${HomeEventKind.branch.prefix}:$petId:${GrowthStage.adult.name}';

  /// 新しいたまごを迎えられる用件（全員がおとな以上で、育てる枠に空きがあるとき）。
  /// 鍵はペットの数で分ける：迎えたあと、次に迎えられるようになったときは別の用件として、また光る
  static HomeEvent? eggReady(Iterable<PetGrowth> pets) {
    final list = pets.toList();
    if (list.isEmpty) return null;
    if (!GrowthRules.canAdoptEgg(list.map((p) => p.stage))) return null;
    if (!PetCare.hasRoom(PetCare.raising(list))) return null;
    return HomeEvent(kind: HomeEventKind.egg, key: eggKey(list.length));
  }

  static String eggKey(int petCount) => '${HomeEventKind.egg.prefix}:$petCount';

  /// もうすぐかえる、おさんぽ相棒ではないたまご（相棒の分は、つぎのお楽しみで伝えている）
  static List<HomeEvent> hatchSoon(Iterable<PetGrowth> pets) => [
    for (final p in byAdoption(pets))
      if (p.stage == GrowthStage.egg && !p.isPartner && p.nearGrowth)
        HomeEvent(
          kind: HomeEventKind.hatch,
          key: '${HomeEventKind.hatch.prefix}:${p.id}',
          petId: p.id,
          petName: p.name,
        ),
  ];

  /// いまある用件すべて（強調の記録の片づけに使う）
  static List<HomeEvent> all(Iterable<PetGrowth> pets) => [
    ...branchReady(pets),
    ...hatchSoon(pets),
    ?eggReady(pets),
  ];

  /// 迎えた順（作成日時、同じなら ID）
  static List<PetGrowth> byAdoption(Iterable<PetGrowth> pets) =>
      [...pets]..sort((a, b) {
        final c = a.createdAt.compareTo(b.createdAt);
        return c != 0 ? c : a.id.compareTo(b.id);
      });

  /// 進化の演出を待っている子（パートナー → 迎えた順）。島で暮らす子もふくむ
  static List<PetGrowth> evolutionQueue(Iterable<PetGrowth> pets) {
    final waiting = byAdoption(pets.where((p) => p.evolutionPending));
    return [
      ...waiting.where((p) => p.isPartner),
      ...waiting.where((p) => !p.isPartner),
    ];
  }
}
