import 'package:flutter/foundation.dart';

import 'food_growth.dart';
import 'growth.dart';

/// たまごのお世話（Ver.2.1。報告書 174 §4）。**数値はここだけ**で変える。
///
/// - なでる：+[patGrowth]（1 日 [patLimit] 回まで）・あたためる：+[warmGrowth]（1 日 1 回）
/// - おさんぽ相棒でなくてもよい。回数はペットごと。しなくても、減る物はない
/// - 育つのは育成エネルギー（`pets.energy`）だけ。**歩数の台帳には書かない**
/// - 入った分は、ごはんの 1 日の上限（[FoodGrowth.dailyCap]）と合わせて数える
///   （かえった日に、上限がもう一度 0 から始まらないように）
class EggCare {
  static const patGrowth = 50;
  static const patLimit = GrowthConfig.touchDailyLimit;
  static const warmGrowth = 200;

  /// あたためたときの なかよし度
  static const warmAffinity = 1;

  /// 続けてなでた回数（今回を含む）：この回から「そっとしてあげよう」
  static const restFrom = 5;

  /// この回から、なかよし度 −1（1 日 1 回まで・0 未満にはしない）。成長は減らない
  static const tiredFrom = 8;

  /// きょうの残り（ステータスに出す。ホームには出さない）
  static String leftToday(PetGrowth p) {
    final pats = (patLimit - p.touchesToday).clamp(0, patLimit);
    return 'なでる：${pats == 0 ? 'きょうは おしまい' : 'あと $pats回'}（1日$patLimit回まで）\n'
        'あたためる：${p.warmedToday ? 'きょうは おしまい' : 'あと 1回'}（1日1回）';
  }

  /// きょうの上限の中で、実際に入る量
  static int amount(int gain, int usedToday) =>
      gain.clamp(0, (FoodGrowth.dailyCap - usedToday).clamp(0, gain)).toInt();

  /// きょう、もう したか。端末の日付が戻っていても「した」のまま
  /// （日付を戻して何度も育てられないように。ごはんの上限と同じ守り）
  static bool doneToday(String? date, String today) =>
      date != null && today.compareTo(date) <= 0;
}

enum WarmStatus {
  /// あたためた
  warmed,

  /// きょうは、もうあたためた（減点はない）
  already,

  /// たまごではない・その子がいない
  unavailable,
}

/// あたためた結果
@immutable
class WarmOutcome {
  const WarmOutcome(this.status, {this.growth = 0, this.evolved = false});
  static const unavailable = WarmOutcome(WarmStatus.unavailable);
  static const already = WarmOutcome(WarmStatus.already);

  final WarmStatus status;

  /// 入った育成エネルギー
  final int growth;

  /// かえった（演出は今までの進化の演出を使う）
  final bool evolved;

  String get line => switch (status) {
    WarmStatus.warmed => '……（ぽかぽか。きもちよさそう）',
    WarmStatus.already => 'もう 十分 あたたかいみたい',
    WarmStatus.unavailable => '',
  };
}
