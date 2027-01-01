/// The Stats screen's sections for one [StudyLog] (already narrowed to the
/// picked subject), in Anki's order with the streak calendar up front.
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/log/fsrs6.dart';
import 'package:tutor/progress/anki_stats.dart';
import 'package:tutor/ui/learn_bits.dart';
import 'package:tutor/ui/learn_tiles.dart';
import 'package:tutor/ui/stats_charts.dart';
import 'package:tutor/ui/stats_sections.dart';
import 'package:tutor/widgets/date_num.dart';

/// Most bars a day chart draws; longer spans are summed into groups.
const int maxBars = 60;

/// Groups [series] (one list per stacked series, one value per day) into
/// at most [maxBars] bars; returns the bars and each bar's first index.
(List<List<int>>, List<int>) stackBars(List<List<int>> series) {
  final grouped = [for (final s in series) binned(s, maxBars)];
  final n = grouped.first.length;
  final days = series.first.length;
  final width = n == 0 ? 1 : (days / n).ceil();
  return (
    [
      for (var i = 0; i < n; i++) [for (final g in grouped) g[i]],
    ],
    [for (var i = 0; i < n; i++) i * width],
  );
}

/// Every section of the screen.
List<Widget> statsBody(
  BuildContext context,
  StudyLog log, {
  required DateTime now,
  required StatsPeriod period,
  required bool byRating,
  required ValueChanged<bool> onByRating,
}) {
  final today = dayOf(now);
  final from = period.startDay(today, log.firstDay);
  final active = activeCards(log);
  return [
    if (log.entries.isEmpty)
      const SizedBox(
        height: 160,
        child: GlyphEmpty(
          icon: Icons.query_stats,
          semanticLabel: 'Nothing studied yet. Stats fill in as you learn.',
        ),
      ),
    ...todaySection(context, todayStats(log.entries, today)),
    ..._calendar(context, log, today, from),
    ..._forecast(context, active, now, period),
    ..._reviews(context, log, today, from, byRating, onByRating),
    ...countsSection(context, cardCounts(log)),
    ...histogramSection(
      context,
      Icons.timelapse,
      semanticLabel: 'Card intervals in days',
      intervals(active),
      mean: num1(intervals(active).mean ?? 0),
    ),
    ...buttonsSection(context, answerButtons(log.entries, from)),
    const LearnHeader(Icons.verified_outlined, semanticLabel: 'True retention'),
    RetentionTable(trueRetention(log.entries, today)),
    ..._fsrs(context, active, now),
  ];
}

List<Widget> _calendar(
  BuildContext context,
  StudyLog log,
  int today,
  int from,
) {
  final days = activity(log.entries);
  final s = streaks(days, today);
  final shown = [
    for (final MapEntry(:key, :value) in days.entries)
      if (key >= from && key <= today) value,
  ];
  return [
    const LearnHeader(Icons.calendar_month_outlined, semanticLabel: 'Calendar'),
    tileWrap([
      StatTile(
        Icons.local_fire_department_outlined,
        semanticLabel: 'Current streak in days',
        '${s.current}',
        color: s.current > 0 ? Theme.of(context).colorScheme.primary : null,
      ),
      StatTile(
        Icons.emoji_events_outlined,
        semanticLabel: 'Longest streak in days',
        '${s.longest}',
      ),
      StatTile(
        Icons.event_available,
        semanticLabel: 'Days studied in the period',
        '${shown.length}/${today - from + 1}',
      ),
    ]),
    // A year at least, as Anki's calendar; longer for All time.
    StatHeatmap(
      days: days,
      from: from < today - 364 ? from : today - 364,
      to: today,
      semanticLabel:
          'Calendar, ${shown.length} days studied, '
          '${shown.fold(0, (a, b) => a + b)} entries',
    ),
    const SizedBox(height: AppSpacing.sm),
  ];
}

List<Widget> _forecast(
  BuildContext context,
  Map<String, FsrsCard> active,
  DateTime now,
  StatsPeriod period,
) {
  final f = forecast(
    active,
    now,
    period == StatsPeriod.all ? null : period.days,
  );
  final (bars, starts) = stackBars([f.days]);
  return [
    const LearnHeader(Icons.upcoming_outlined, semanticLabel: 'Future due'),
    StatBars(
      bars: bars,
      colors: [Theme.of(context).colorScheme.primary],
      labels: [for (final s in starts) '+$s'],
      semanticLabel:
          'Future due: ${f.today} today, ${f.tomorrow} tomorrow, '
          '${f.total} in the period',
    ),
    tileWrap([
      StatTile(
        Icons.today,
        semanticLabel: 'Due today, overdue included',
        '${f.today}',
      ),
      StatTile(Icons.event, semanticLabel: 'Due tomorrow', '${f.tomorrow}'),
      StatTile(
        Icons.functions,
        semanticLabel: 'Due in the period',
        '${f.total}',
      ),
      StatTile(
        Icons.speed,
        semanticLabel: 'Daily load',
        num1(dailyLoad(active)),
      ),
    ]),
  ];
}

List<Widget> _reviews(
  BuildContext context,
  StudyLog log,
  int today,
  int from,
  bool byRating,
  ValueChanged<bool> onByRating,
) {
  final days = perDay(log.entries, from, today);
  final sum = summarize(days, log.entries, from, today);
  final series = byRating
      ? [
          for (var g = 0; g < 4; g++) [for (final d in days) d.grades[g]],
        ]
      : [
          for (var k = 0; k < 3; k++) [for (final d in days) d.kinds[k]],
        ];
  final (bars, starts) = stackBars(series);
  return [
    Row(
      children: [
        const LearnHeader(Icons.bar_chart, semanticLabel: 'Reviews per day'),
        const Spacer(),
        GlyphChip(
          icon: Icons.eco_outlined,
          semanticLabel: 'By card age',
          selected: !byRating,
          onSelected: () => onByRating(false),
        ),
        const SizedBox(width: AppSpacing.xs),
        GlyphChip(
          icon: Icons.check,
          semanticLabel: 'By rating',
          selected: byRating,
          onSelected: () => onByRating(true),
        ),
      ],
    ),
    StatBars(
      bars: bars,
      colors: byRating ? gradeColors(context) : kindColors(context),
      labels: [for (final s in starts) dateNum(dateOfDay(from + s))],
      semanticLabel:
          'Reviews per day, ${sum.total} in ${sum.days} days, '
          '${byRating ? 'by rating' : 'by card age'}',
    ),
    tileWrap([
      StatTile(
        Icons.functions,
        semanticLabel: 'Total in the period',
        '${sum.total}',
      ),
      StatTile(
        Icons.event_available,
        semanticLabel: 'Mean per day studied',
        num1(sum.perStudiedDay),
      ),
      StatTile(
        Icons.date_range,
        semanticLabel: 'Mean per day',
        num1(sum.perDay),
      ),
      StatTile(
        Icons.timer_outlined,
        semanticLabel: 'Minutes answering',
        minutesNum((sum.durMs / 60000).round()),
      ),
    ]),
  ];
}

List<Widget> _fsrs(
  BuildContext context,
  Map<String, FsrsCard> active,
  DateTime now,
) {
  final d = difficulties(active);
  final s = stabilities(active);
  final r = retrievabilities(active, now);
  return [
    ...histogramSection(
      context,
      Icons.fitness_center,
      semanticLabel: 'Card difficulty',
      d,
      mean: pct(d.mean == null ? null : (d.mean! * 100).round()),
    ),
    ...histogramSection(
      context,
      Icons.anchor,
      semanticLabel: 'Card stability in days',
      s,
      mean: num1(s.mean ?? 0),
    ),
    ...histogramSection(
      context,
      Icons.psychology_outlined,
      semanticLabel: 'Card retrievability now',
      r,
      mean: pct(r.mean == null ? null : (r.mean! * 100).round()),
    ),
  ];
}
