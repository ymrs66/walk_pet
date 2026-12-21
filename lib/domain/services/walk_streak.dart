import 'streak_service.dart';

/// Phase 1c の連続記録・おやすみ券の決まり（数値はここだけ。後から変えられる）
class WalkStreakConfig {
  const WalkStreakConfig({
    this.successSteps = StreakService.successThreshold,
    this.ticketEvery = 7,
    this.maxTickets = 2,
    this.pendingGraceDays = 7,
  });

  /// おさんぽ成功の歩数
  final int successSteps;

  /// 何日続けるごとにおやすみ券を 1 枚もらえるか
  final int ticketEvery;

  /// おやすみ券を持てる上限
  final int maxTickets;

  /// 旧い決まり（[WalkStreak.computeBeforeDailyRule]）だけで使う：取得できていない・失敗した日を
  /// 「保留」にしておく日数
  final int pendingGraceDays;
}

/// 台帳の 1 日分（連続記録の判定に使う分だけ）
class WalkDay {
  const WalkDay({required this.maxSteps, required this.hasValue});

  /// これまでに取得できた最大の歩数
  final int maxSteps;

  /// 一度でも値を取得できた（0 歩を含む）。false なら取得に失敗した・届いていない日
  final bool hasValue;
}

/// 連続記録を数え始める点（移行・アップデートの時点の連続記録を引き継ぐ）
class WalkStreakAnchor {
  const WalkStreakAnchor({
    required this.date,
    required this.streak,
    required this.runStart,
    this.tickets = 0,
  });

  /// この日まで判定済み（次の日から台帳で判定する）
  final String date;
  final int streak;

  /// その連続が始まった日（ボーナスの二重付与を防ぐ）
  final String? runStart;

  /// その時点で持っていたおやすみ券
  final int tickets;

  /// 保存されている連続記録から作る（[today] の時点。古い連続は引き継がない）
  factory WalkStreakAnchor.fromLegacy({
    required int currentStreak,
    required String lastSuccessDate,
    required String today,
  }) {
    final yesterday = addDays(today, -1);
    if (currentStreak > 0 &&
        (lastSuccessDate == today || lastSuccessDate == yesterday)) {
      return WalkStreakAnchor(
        date: lastSuccessDate,
        streak: currentStreak,
        runStart: addDays(lastSuccessDate, -(currentStreak - 1)),
      );
    }
    return WalkStreakAnchor(date: yesterday, streak: 0, runStart: null);
  }
}

/// ボーナス（連続が [reachedDate] に [day] 日に届いた）
typedef WalkBonus = ({StreakBonus bonus, String runStart, String reachedDate});

class WalkStreakResult {
  const WalkStreakResult({
    required this.streak,
    required this.lastSuccessDate,
    required this.runStart,
    required this.tickets,
    required this.best,
    required this.bonuses,
    required this.restDays,
    this.settled,
  });

  final int streak;
  final String lastSuccessDate;
  final String? runStart;
  final int tickets;

  /// この計算の中での最長（保存済みの最長とは呼ぶ側で大きいほうを取る）
  final int best;
  final List<WalkBonus> bonuses;

  /// おやすみ券で埋めた日
  final List<String> restDays;

  /// 昨日までの判定が終わった状態。次からはここから数える（終わった日を判定し直さない）
  final WalkStreakAnchor? settled;
}

/// やさしい連続記録（Phase 1c・6-5、報告書05 F2・121・122）。
class WalkStreak {
  /// 連続ボーナスでもらえる食材と、もらえる日（Ver.2.1：保存と「手に入れ方」で同じ値を使う）
  static const bonusFood = 'kinomi';
  static const bonusDays = [3, 7];
  /// 当日にアプリを開いて確認した歩数（[days]）から数える。
  ///
  /// - 確認した歩数が 1,000 歩以上の日：連続 +1。[WalkStreakConfig.ticketEvery] 日ごとに
  ///   おやすみ券 +1（上限あり）
  /// - 今日：まだ途中なので、届いていなければ数えない（途切れない）
  /// - 開いたが取得に失敗した日：途切れない・数えない・券も使わない
  /// - 確認した歩数が足りない日・開かなかった日（[days] にない日）：券が要る日。
  ///   続いた「券が要る日」の**全部を補えるときだけ**使って連続を保つ。足りなければ
  ///   券は残して、連続を 0 に戻す
  /// - 台帳を始める前の日（機種変更・歩数の記録の削除で台帳がない期間）：途切れない
  /// - もう判定した日は変えない（[WalkStreakResult.settled] から続ける）
  ///
  /// [knownSuccess]：もう達成した日として保存してある日。歩数の記録が消えても取り消さない。
  static WalkStreakResult compute({
    required WalkStreakAnchor anchor,
    required Map<String, WalkDay> days,
    required String ledgerStart,
    required String today,
    String knownSuccess = '',
    WalkStreakConfig config = const WalkStreakConfig(),
  }) {
    var streak = anchor.streak;
    var runStart = anchor.runStart;
    var lastSuccess = streak == 0
        ? ''
        : knownSuccess.isEmpty
        ? anchor.date
        : knownSuccess;
    var tickets = anchor.tickets;
    var best = streak;
    final bonuses = <WalkBonus>[];
    final restDays = <String>[];
    var gap = <String>[]; // 券が要る日（まだ決めていない分）

    void closeGap() {
      if (gap.isEmpty) return;
      if (streak > 0) {
        if (gap.length <= tickets) {
          tickets -= gap.length;
          restDays.addAll(gap);
        } else {
          streak = 0;
          runStart = null;
          lastSuccess = '';
        }
      }
      gap = [];
    }

    WalkStreakAnchor? settled;
    for (
      var d = addDays(anchor.date, 1);
      d.compareTo(today) <= 0;
      d = addDays(d, 1)
    ) {
      final isToday = d == today;
      if (isToday) {
        closeGap();
        settled = WalkStreakAnchor(
          date: addDays(today, -1),
          streak: streak,
          runStart: runStart,
          tickets: tickets,
        );
      }
      final day = days[d];
      if (d == knownSuccess ||
          (day != null && day.maxSteps >= config.successSteps)) {
        closeGap();
        if (streak == 0) runStart = d;
        streak++;
        lastSuccess = d;
        if (streak > best) best = streak;
        for (final (n, bonus) in const [
          (3, StreakBonus.day3),
          (7, StreakBonus.day7),
        ]) {
          if (streak == n) {
            bonuses.add((bonus: bonus, runStart: runStart!, reachedDate: d));
          }
        }
        if (streak % config.ticketEvery == 0 && tickets < config.maxTickets) {
          tickets++;
        }
        continue;
      }
      if (isToday) continue; // 今日はまだ途中
      if (d.compareTo(ledgerStart) < 0) continue;
      if (day != null && !day.hasValue) continue; // 開いたが取得に失敗した
      gap.add(d);
    }
    return WalkStreakResult(
      streak: streak,
      lastSuccessDate: lastSuccess,
      runStart: runStart,
      tickets: tickets,
      best: best,
      bonuses: bonuses,
      restDays: restDays,
      settled: settled,
    );
  }

  /// 版 11 までの決まり（開かなかった日も、あとから取得した歩数で数える）。
  /// **新しい決まりへ切り替えるときに、それまでの連続記録を確定するためだけに使う**（`DailyRule`）
  static WalkStreakResult computeBeforeDailyRule({
    required WalkStreakAnchor anchor,
    required Map<String, WalkDay> days,
    required String ledgerStart,
    required String today,
    WalkStreakConfig config = const WalkStreakConfig(),
  }) {
    var streak = anchor.streak;
    var runStart = anchor.runStart;
    var lastSuccess = streak > 0 ? anchor.date : '';
    var tickets = 0;
    var best = streak;
    final bonuses = <WalkBonus>[];
    final restDays = <String>[];

    for (
      var d = addDays(anchor.date, 1);
      d.compareTo(today) <= 0;
      d = addDays(d, 1)
    ) {
      final day = days[d];
      final success = day != null && day.maxSteps >= config.successSteps;
      if (success) {
        if (streak == 0) runStart = d;
        streak++;
        lastSuccess = d;
        if (streak > best) best = streak;
        if (streak == 3) {
          bonuses.add((
            bonus: StreakBonus.day3,
            runStart: runStart!,
            reachedDate: d,
          ));
        }
        if (streak == 7) {
          bonuses.add((
            bonus: StreakBonus.day7,
            runStart: runStart!,
            reachedDate: d,
          ));
        }
        if (streak % config.ticketEvery == 0 && tickets < config.maxTickets) {
          tickets++;
        }
        continue;
      }
      if (d == today) continue; // 今日はまだ途中
      final age = daysBetween(d, today);
      final pending =
          d.compareTo(ledgerStart) < 0 ||
          ((day == null || !day.hasValue) && age <= config.pendingGraceDays);
      if (pending) continue;
      // 歩数が足りなかった日
      if (streak == 0) continue;
      if (tickets > 0) {
        tickets--;
        restDays.add(d);
        continue;
      }
      streak = 0;
      runStart = null;
    }
    return WalkStreakResult(
      streak: streak,
      lastSuccessDate: lastSuccess,
      runStart: runStart,
      tickets: tickets,
      best: best,
      bonuses: bonuses,
      restDays: restDays,
    );
  }
}

/// yyyy-MM-dd に日数を足す（夏時間の影響を受けないように暦で計算する）
String addDays(String date, int n) {
  final d = DateTime.parse(date);
  final r = DateTime.utc(d.year, d.month, d.day + n);
  return '${r.year}-${r.month.toString().padLeft(2, '0')}-${r.day.toString().padLeft(2, '0')}';
}

/// [from] から [to] までの日数
int daysBetween(String from, String to) {
  final a = DateTime.parse(from);
  final b = DateTime.parse(to);
  return DateTime.utc(
    b.year,
    b.month,
    b.day,
  ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
}
