/// The month on the Unlock screen: book-guard's pace cells for the tutor
/// gate. A past day and today show `done/asked` (green when done reached
/// the ask, red when a past day fell short); a later day shows the own
/// minutes the gate will ask (`required`), the simulated day
/// `simulated total/required` in bold. Tap today or a later day to move the
/// `±N` simulation there.
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/progress/unlock_forecast.dart';
import 'package:tutor/widgets/date_num.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// Where a cell sits relative to today.
enum MonthKind {
  /// Before today.
  past,

  /// Today.
  today,

  /// After today.
  future,
}

/// One day of the month grid.
class MonthCell {
  /// Creates the cell.
  const new({
    required this.day,
    required this.kind,
    this.asked,
    this.done = 0,
    this.simulated = 0,
    this.unmet = false,
  });

  /// The date (UTC midnight).
  final DateTime day;

  /// Past, today or later.
  final MonthKind kind;

  /// Past/today: the day's quota; later: the own minutes the gate asks.
  /// Null when the worker sent none for it.
  final int? asked;

  /// Minutes the ledger paid that day (past and today).
  final int done;

  /// The simulation's delta when it falls on this day.
  final int simulated;

  /// The simulation leaves the gate shut.
  final bool unmet;

  /// The minutes the day reached its ask with (past/today: done; the
  /// simulated later day: what the simulation adds to the ask).
  bool get met => switch (kind) {
    _ when asked == null => false,
    MonthKind.future => simulated != 0 && !unmet,
    _ => done >= asked!,
  };

  /// A past day that asked minutes and got fewer, or a simulated shortfall.
  bool get missed =>
      asked != null &&
      (kind == MonthKind.past && done < asked! ||
          kind == MonthKind.future && unmet);

  /// What the cell shows under the date.
  String get mark {
    final a = asked;
    if (a == null) return '-';
    if (kind != MonthKind.future) return '$done/$a';
    if (simulated == 0) return '$a';
    return '${math.max(0, a + simulated)}/$a';
  }

  /// The screen reader's line.
  String get spoken {
    final a = asked;
    final when = dateNum(day);
    if (a == null) return '$when: no plan';
    if (kind != MonthKind.future) {
      final state = met
          ? 'met'
          : missed
          ? 'missed'
          : 'open';
      return '$when: $done of $a minutes, $state';
    }
    final sim = simulated == 0
        ? ''
        : ', simulated ${simulated > 0 ? '+' : ''}$simulated'
              '${unmet ? ', gate stays shut' : ''}';
    return '$when: $a to do$sim';
  }
}

/// The cells of today's month: [days] is the walk (today first), [past]
/// the quotas of the month's 1st up to yesterday, [done] the minutes paid
/// per `yyyy-MM-dd`.
List<MonthCell> monthCells({
  required List<UnlockDay> days,
  required List<int> past,
  required Map<String, int> done,
}) {
  final today = days.first.day;
  final count = DateTime.utc(today.year, today.month + 1, 0).day;
  return [
    for (var n = 1; n <= count; n++)
      _cell(DateTime.utc(today.year, today.month, n), today, days, past, done),
  ];
}

MonthCell _cell(
  DateTime day,
  DateTime today,
  List<UnlockDay> days,
  List<int> past,
  Map<String, int> done,
) {
  final paid = done[isoDate(day)] ?? 0;
  if (day.isBefore(today)) {
    final i = day.day - 1;
    return MonthCell(
      day: day,
      kind: MonthKind.past,
      asked: i < past.length ? past[i] : null,
      done: paid,
    );
  }
  final offset = day.difference(today).inDays;
  final walked = offset < days.length ? days[offset] : null;
  if (offset == 0) {
    return MonthCell(
      day: day,
      kind: MonthKind.today,
      asked: walked?.quota,
      done: paid,
      simulated: walked?.simulated ?? 0,
    );
  }
  return MonthCell(
    day: day,
    kind: MonthKind.future,
    asked: walked?.required,
    simulated: walked?.simulated ?? 0,
    unmet: walked?.unmet ?? false,
  );
}

/// The month grid: weekday dots, then one row per week, Monday first.
class UnlockMonth extends StatelessWidget {
  /// Creates the grid.
  const new({
    required this.cells,
    required this.selected,
    required this.onTap,
    super.key,
  });

  /// The month's days, the 1st first.
  final List<MonthCell> cells;

  /// The simulation's day.
  final DateTime selected;

  /// Picks today or a later day for the simulation.
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final lead = cells.first.day.weekday - 1;
    final slots = <MonthCell?>[
      ...List<MonthCell?>.filled(lead, null),
      ...cells,
    ];
    while (slots.length % 7 != 0) {
      slots.add(null);
    }
    return Column(
      children: [
        const _WeekdayDots(),
        for (var w = 0; w < slots.length; w += 7)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final c in slots.sublist(w, w + 7))
                Expanded(
                  child: c == null
                      ? const SizedBox.shrink()
                      : MonthDayCell(
                          cell: c,
                          selected: c.day == selected,
                          onTap: c.kind == MonthKind.past
                              ? null
                              : () => onTap(c.day),
                        ),
                ),
            ],
          ),
      ],
    );
  }
}

/// Seven dots, Monday first; Saturday and Sunday larger, in the accent.
class _WeekdayDots extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
        child: Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Center(
                  child: Container(
                    width: i >= 5 ? 10 : 5,
                    height: i >= 5 ? 10 : 5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i >= 5 ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One day of the grid: its date, a check or a cross, and its mark.
class MonthDayCell extends StatelessWidget {
  /// Creates the cell.
  const new({
    required this.cell,
    required this.selected,
    required this.onTap,
    super.key,
  });

  /// The day.
  final MonthCell cell;

  /// Whether it is the simulation's day.
  final bool selected;

  /// Selects it (null: a past day).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = cell;
    final fill = c.met
        ? AppPalette.success.withValues(alpha: 0.25)
        : c.missed
        ? AppPalette.danger.withValues(alpha: 0.2)
        : null;
    final border = selected
        ? AppPalette.warning
        : c.kind == MonthKind.today
        ? scheme.primary
        : scheme.outlineVariant;
    final muted = c.kind == MonthKind.future && c.simulated == 0;
    return SpokenLabel(
      semanticLabel: c.spoken,
      button: onTap != null,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(2),
        // one-look: a calendar day; fill and line say met, missed, picked
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppSpacing.xs),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            decoration: BoxDecoration(
              color: fill,
              border: Border.all(color: border, width: selected ? 2 : 1),
              borderRadius: BorderRadius.circular(AppSpacing.xs),
            ),
            child: Column(
              children: [
                FittedBox(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '${c.day.day}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: c.kind == MonthKind.today
                              ? FontWeight.w700
                              : null,
                        ),
                      ),
                      if (c.met)
                        const Icon(
                          Icons.check,
                          size: 12,
                          color: AppPalette.success,
                        )
                      else if (c.missed)
                        const Icon(
                          Icons.close,
                          size: 12,
                          color: AppPalette.danger,
                        ),
                    ],
                  ),
                ),
                FittedBox(
                  child: Text(
                    c.mark,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 12,
                      color: muted ? scheme.onSurfaceVariant : null,
                      fontWeight: c.simulated != 0 ? FontWeight.w700 : null,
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
}
