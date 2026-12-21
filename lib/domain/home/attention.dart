import 'dart:convert';

import 'package:flutter/foundation.dart';

/// 大事な用件の「強調」の記録（Ver.2.1 Step 1。報告書 165 §4）。用件 1 つ分。
///
/// 端末の設定（SharedPreferences）に置く。遊びの記録ではないので DB には入れない。
/// 失っても、もう一度光るだけ（用件そのものは、いまのデータから決まる）
@immutable
class AttentionRecord {
  const AttentionRecord({this.plays = 0, this.lastAt, this.seen = false});

  /// 光らせた回数（途中で止まった回もふくむ）
  final int plays;

  /// 最後に光り始めた時刻
  final DateTime? lastAt;

  /// 押して中を見た（もう光らせない・印も出さない）
  final bool seen;

  AttentionRecord started(DateTime now) =>
      AttentionRecord(plays: plays + 1, lastAt: now, seen: seen);

  AttentionRecord confirmed() =>
      AttentionRecord(plays: plays, lastAt: lastAt, seen: true);

  Map<String, Object?> toJson() => {
    'p': plays,
    if (lastAt != null) 't': lastAt!.toUtc().toIso8601String(),
    if (seen) 's': true,
  };

  /// 読めない値は「まだ光っていない」とみなす（光らないより、もう一度光るほうがよい）
  static AttentionRecord fromJson(Object? v) {
    if (v is! Map) return const AttentionRecord();
    final p = v['p'];
    final t = v['t'];
    return AttentionRecord(
      plays: p is int && p >= 0 ? p : 0,
      lastAt: t is String ? DateTime.tryParse(t)?.toLocal() : null,
      seen: v['s'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AttentionRecord &&
      other.plays == plays &&
      other.lastAt == lastAt &&
      other.seen == seen;

  @override
  int get hashCode => Object.hash(plays, lastAt, seen);
}

/// 強調の決まり（純粋な関数。数値はここだけ）
class AttentionRules {
  /// 1 つの用件で光らせる回数の上限（途中で止まった回もふくむ）
  static const maxPlays = 2;

  /// 次に光らせるまでの間（起動しなおしただけでは、光らせない）
  static const gap = Duration(minutes: 30);

  /// 1 回の長さ
  static const length = Duration(seconds: 5);

  /// 見えるようになってから光り始めるまで（画面の切り替えの途中で始めない）
  static const delay = Duration(seconds: 1);

  /// いま光らせてよいか。時刻が前の記録より前（時計を戻した）なら光らせない
  static bool canPlay(AttentionRecord? r, DateTime now) {
    if (r == null) return true;
    if (r.seen || r.plays >= maxPlays) return false;
    final last = r.lastAt;
    if (last == null) return true;
    if (now.isBefore(last)) return false;
    return now.difference(last) >= gap;
  }

  /// 次に光らせてよくなる時刻（もう光らせないなら null）
  static DateTime? nextAt(AttentionRecord? r) {
    if (r == null || r.lastAt == null) return null;
    if (r.seen || r.plays >= maxPlays) return null;
    return r.lastAt!.add(gap);
  }

  /// 静かな「！」を出すか（確認するまで出す）
  static bool showMark(AttentionRecord? r) => !(r?.seen ?? false);

  // ---- 保存の形 ----

  static Map<String, AttentionRecord> decode(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return const {};
      return {
        for (final e in m.entries)
          if (e.key is String)
            e.key as String: AttentionRecord.fromJson(e.value),
      };
    } catch (_) {
      return const {};
    }
  }

  static String encode(Map<String, AttentionRecord> m) =>
      jsonEncode({for (final e in m.entries) e.key: e.value.toJson()});
}
