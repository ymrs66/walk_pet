import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/clock.dart';
import '../../../data/store/game_store.dart';
import '../../../data/models/health_permission_status.dart';
import '../../../domain/help/help_topics.dart';
import '../../../domain/services/step_sync_coordinator.dart';
import '../../../domain/services/streak_service.dart';
import '../../widgets/home/home_dialogs.dart';
import '../../providers/providers.dart';
import 'achievements_view.dart';

/// きろく（Phase 2b）：きょうの歩数・日ごとの歩数・カレンダー・かんたんなグラフ・連続記録。
///
/// 取得できなかった日・開かなかった日は「？」「―」で表し、**0 歩として表示しない**。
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
  DateTime? _selected;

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
                    ? () => setState(() {
                        _monthOffset--;
                        _selected = null;
                      })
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
                    ? () => setState(() {
                        _monthOffset++;
                        _selected = null;
                      })
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          _MonthCalendar(
            month: DateTime(now.year, now.month + _monthOffset),
            days: days,
            today: now,
            selected: _selected == null ? null : _key(_selected!),
            onSelect: (d) => setState(() => _selected = d),
          ),
          if (_selected case final d?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _dayDetail(
                  d,
                  days[_key(d)],
                  isToday: _key(d) == _key(now),
                  zeroMayBeDenied:
                      ref.watch(healthPermissionProvider) ==
                      HealthPermissionStatus.requested,
                ),
                key: const Key('day-detail'),
                style: const TextStyle(fontSize: 12, height: 1.5),
              ),
            ),
          const SizedBox(height: 12),
          const _Legend(),
          const SizedBox(height: 8),
          Text(
            HelpTopics.todayOnly,
            style: TextStyle(
              fontSize: 11,
              color: Colors.grey.shade600,
              height: 1.5,
            ),
          ),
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

/// 7 日間の棒グラフ。わからない日は枠だけで「？」、開かなかった日は「―」
class _WeekChart extends StatelessWidget {
  const _WeekChart({required this.days, required this.today, this.todayStep});
  final Map<String, StepDayRecord> days;
  final DateTime today;
  final int? todayStep;

  @override
  Widget build(BuildContext context) {
    final list = <(DateTime, int?, bool)>[];
    for (var i = 6; i >= 0; i--) {
      final d = DateTime(today.year, today.month, today.day - i);
      final r = days[_key(d)];
      int? v = r != null && r.known ? r.maxSteps : null;
      if (i == 0 && todayStep != null) v = math.max(v ?? 0, todayStep!);
      list.add((d, v, r?.isUnopened ?? false));
    }
    final maxV = math.max(
      StreakService.successThreshold * 2,
      list.map((e) => e.$2 ?? 0).fold(0, math.max),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (d, v, unopened) in list)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    v == null
                        ? (unopened ? '―' : '？')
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
    required this.selected,
    required this.onSelect,
  });
  final DateTime month;
  final Map<String, StepDayRecord> days;
  final DateTime today;
  final String? selected;
  final ValueChanged<DateTime> onSelect;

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
                selected:
                    selected == _key(DateTime(month.year, month.month, day)),
                onTap: () => onSelect(DateTime(month.year, month.month, day)),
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
    required this.selected,
    required this.onTap,
  });
  final DateTime date;
  final StepDayRecord? record;
  final DateTime today;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final future = date.isAfter(today);
    final mark = future ? null : _DayMark.of(record);
    final isToday =
        date.year == today.year &&
        date.month == today.month &&
        date.day == today.day;
    return Semantics(
      button: mark != null,
      selected: selected,
      label: '${date.month}月${date.day}日 ${mark?.label ?? ''}',
      excludeSemantics: true,
      child: GestureDetector(
        key: Key('day-${_key(date)}'),
        behavior: HitTestBehavior.opaque,
        onTap: mark == null ? null : onTap,
        child: Container(
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: mark?.color ?? Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: isToday || selected
                ? Border.all(
                    color: selected
                        ? const Color(0xFF5B8DB8)
                        : const Color(0xFF8CC26B),
                    width: 2,
                  )
                : null,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('${date.day}', style: const TextStyle(fontSize: 11)),
                Text(mark?.symbol ?? '', style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// カレンダーの印（Phase 6-5）。歩数不足・未確認・取得失敗・おやすみ券を分けて見せる
enum _DayMark {
  walked('🐾', Color(0xFFDCEFCB), '${StreakService.successThreshold}歩以上'),
  rested('🎫', Color(0xFFFFF0CC), 'おやすみ券で 連続記録を守った日'),
  short('・', Color(0xFFF6FAF0), '${StreakService.successThreshold}歩未満'),
  unopened('―', Colors.transparent, 'アプリを開かなかった日（未確認）'),
  failed('？', Color(0xFFF1F1F1), '歩数を取得できなかった日');

  const _DayMark(this.symbol, this.color, this.label);
  final String symbol;
  final Color color;
  final String label;

  /// 記録がない日（遊び始める前・今日まだ確認していない）は null
  static _DayMark? of(StepDayRecord? r) {
    if (r == null) return null;
    if (r.rested) return rested;
    if (r.isUnopened) return unopened;
    if (!r.known) return failed; // 0 歩ではない
    return r.maxSteps >= StreakService.successThreshold ? walked : short;
  }
}

/// えらんだ日の説明（1〜2 行）
String _dayDetail(
  DateTime date,
  StepDayRecord? r, {
  required bool isToday,
  required bool zeroMayBeDenied,
}) {
  final day = '${date.month}/${date.day}';
  if (r == null) return day;
  if (r.rested) {
    final why = r.isUnopened ? 'アプリを開かなかった日' : '確認した歩数は ${r.maxSteps}歩';
    return '$day　$why。おやすみ券を1枚使って、連続記録を守りました';
  }
  if (r.isUnopened) return '$day　アプリを開かなかった日です（歩数は確認していません）';
  if (!r.known) {
    return isToday
        ? '$day　歩数を取得できませんでした。きょうのうちなら、取得できたときに反映されます'
        : '$day　アプリは開きましたが、歩数を取得できませんでした。連続記録は とぎれません';
  }
  if (r.maxSteps == 0 && zeroMayBeDenied) {
    return '$day　確認した歩数は 0歩。歩いたのに 0歩のときは、ヘルスケアの「歩数」の読み取りが'
        'オフになっているのかもしれません';
  }
  return '$day　確認した歩数は ${r.maxSteps}歩${isToday ? '（きょうは まだ途中）' : ''}';
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) => Text(
    '${[for (final m in _DayMark.values) '${m.symbol} ${m.label}'].join('\n')}\n'
    '日付をタップすると、その日のことが見られます',
    style: TextStyle(fontSize: 11, color: Colors.grey.shade600, height: 1.5),
  );
}
