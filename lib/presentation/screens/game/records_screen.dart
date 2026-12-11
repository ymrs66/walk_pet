import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/clock.dart';
import '../../../data/store/game_store.dart';
import '../../../domain/services/step_sync_coordinator.dart';
import '../../../domain/services/streak_service.dart';
import '../../widgets/home/home_dialogs.dart';
import '../../providers/providers.dart';
import 'achievements_view.dart';

/// きろく（Phase 2b）：きょうの歩数・日ごとの歩数・カレンダー・かんたんなグラフ・連続記録。
///
/// 取得できなかった日・記録のない日は「？」「―」で表し、**0 歩として表示しない**。
final stepDaysProvider = FutureProvider.autoDispose<Map<String, StepDayRecord>>(
  (ref) async {
    ref.watch(gameStateProvider.select((s) => s.revision));
    final today = AppClock.now();
    final from = DateTime(today.year, today.month - 1, 1);
    final list = await ref
        .read(gameActionsProvider)
        .stepDays(
          StepSyncCoordinator.dateString(from),
          StepSyncCoordinator.dateString(today),
        );
    return {for (final d in list) d.date: d};
  },
);

class RecordsScreen extends ConsumerStatefulWidget {
  const RecordsScreen({super.key});

  @override
  ConsumerState<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends ConsumerState<RecordsScreen> {
  int _monthOffset = 0;

  @override
  Widget build(BuildContext context) {
    final days = ref.watch(stepDaysProvider).valueOrNull ?? const {};
    final streak = ref.watch(streakProvider);
    final total = ref.watch(totalStepsProvider);
    final step = ref.watch(stepProvider).valueOrNull;
    final now = AppClock.now();
    final todayKnown = step != null && !step.loadFailed;
    return Scaffold(
      appBar: AppBar(title: const Text('きろく')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              _Stat(
                label: 'きょう',
                value: todayKnown ? '${step.steps}' : '？',
                unit: '歩',
              ),
              _Stat(label: '連続', value: '${streak.currentStreak}', unit: '日'),
              _Stat(label: 'さいこう', value: '${streak.bestStreak}', unit: '日'),
              _Stat(
                label: 'おやすみ券 ⓘ',
                value: '${streak.restTickets}',
                unit: '枚',
                onTap: () =>
                    showRestTicketHelp(context, tickets: streak.restTickets),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'これまでの合計 $total 歩',
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 16),
          const Text('この 7 日間', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SizedBox(
            height: 170,
            child: _WeekChart(
              days: days,
              today: now,
              todayStep: todayKnown ? step.steps : null,
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              IconButton(
                onPressed: _monthOffset > -1
                    ? () => setState(() => _monthOffset--)
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  () {
                    final m = DateTime(now.year, now.month + _monthOffset);
                    return '${m.year}年${m.month}月';
                  }(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: _monthOffset < 0
                    ? () => setState(() => _monthOffset++)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          _MonthCalendar(
            month: DateTime(now.year, now.month + _monthOffset),
            days: days,
            today: now,
          ),
          const SizedBox(height: 12),
          const _Legend(),
          const SizedBox(height: 20),
          const AchievementsSection(),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    required this.unit,
    this.onTap,
  });
  final String label;
  final String value;
  final String unit;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Card(
      margin: const EdgeInsets.all(3),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            children: [
              Text(label, style: const TextStyle(fontSize: 11)),
              FittedBox(
                child: Text(
                  '$value$unit',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String _key(DateTime d) => StepSyncCoordinator.dateString(d);

/// 7 日間の棒グラフ。わからない日は点線の枠と「？」
class _WeekChart extends StatelessWidget {
  const _WeekChart({required this.days, required this.today, this.todayStep});
  final Map<String, StepDayRecord> days;
  final DateTime today;
  final int? todayStep;

  @override
  Widget build(BuildContext context) {
    final list = <(DateTime, int?)>[];
    for (var i = 6; i >= 0; i--) {
      final d = DateTime(today.year, today.month, today.day - i);
      final r = days[_key(d)];
      int? v = r != null && r.known ? r.maxSteps : null;
      if (i == 0 && todayStep != null) v = math.max(v ?? 0, todayStep!);
      list.add((d, v));
    }
    final maxV = math.max(
      StreakService.successThreshold * 2,
      list.map((e) => e.$2 ?? 0).fold(0, math.max),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (d, v) in list)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    v == null
                        ? '？'
                        : (v >= 1000
                              ? '${(v / 1000).toStringAsFixed(1)}k'
                              : '$v'),
                    style: const TextStyle(fontSize: 10),
                  ),
                  const SizedBox(height: 2),
                  if (v == null)
                    Container(
                      height: 40,
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey.shade400),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    )
                  else
                    Container(
                      height: math.max(3, 90 * v / maxV),
                      decoration: BoxDecoration(
                        color: v >= StreakService.successThreshold
                            ? const Color(0xFF8CC26B)
                            : const Color(0xFFC9E3B6),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    '${d.month}/${d.day}',
                    style: const TextStyle(fontSize: 10),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _MonthCalendar extends StatelessWidget {
  const _MonthCalendar({
    required this.month,
    required this.days,
    required this.today,
  });
  final DateTime month;
  final Map<String, StepDayRecord> days;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month, 1);
    final count = DateTime(month.year, month.month + 1, 0).day;
    final lead = first.weekday % 7; // 日曜はじまり
    const week = ['日', '月', '火', '水', '木', '金', '土'];
    return Column(
      children: [
        Row(
          children: [
            for (final w in week)
              Expanded(
                child: Center(
                  child: Text(w, style: const TextStyle(fontSize: 11)),
                ),
              ),
          ],
        ),
        GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: 0.9,
          children: [
            for (var i = 0; i < lead; i++) const SizedBox(),
            for (var day = 1; day <= count; day++)
              _DayCell(
                date: DateTime(month.year, month.month, day),
                record: days[_key(DateTime(month.year, month.month, day))],
                today: today,
              ),
          ],
        ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.record,
    required this.today,
  });
  final DateTime date;
  final StepDayRecord? record;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final future = date.isAfter(today);
    final r = record;
    String mark;
    Color bg;
    if (future) {
      mark = '';
      bg = Colors.transparent;
    } else if (r == null) {
      mark = '―'; // 記録のない日（台帳を始める前など）
      bg = Colors.transparent;
    } else if (!r.known) {
      mark = '？'; // 取得できなかった（0 歩ではない）
      bg = const Color(0xFFF1F1F1);
    } else if (r.maxSteps >= StreakService.successThreshold) {
      mark = '🐾';
      bg = const Color(0xFFDCEFCB);
    } else {
      mark = '・';
      bg = const Color(0xFFF6FAF0);
    }
    final isToday =
        date.year == today.year &&
        date.month == today.month &&
        date.day == today.day;
    return Container(
      margin: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: isToday
            ? Border.all(color: const Color(0xFF8CC26B), width: 2)
            : null,
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('${date.day}', style: const TextStyle(fontSize: 11)),
            Text(mark, style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) => Text(
    '🐾 ${StreakService.successThreshold}歩以上　・ 歩いた日　？ 歩数を取得できなかった日（0歩ではありません）　― 記録のない日',
    style: TextStyle(fontSize: 11, color: Colors.grey.shade600, height: 1.5),
  );
}
