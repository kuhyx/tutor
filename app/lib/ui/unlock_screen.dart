/// Unlock forecast (Home menu, `/unlock`): this month as a grid of
/// `done/asked` days (`unlock_month.dart`), then the own minutes the
/// evening gate asks today and on each of the next two weeks, every day
/// assumed to meet its quota exactly, with one `±N` simulation on a tapped
/// day (book-guard's pace view, for the tutor gate). Computed on this
/// device from `stats.forecast` (`progress/unlock_forecast.dart`); writes
/// nothing.
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/home/remote_bits.dart';
import 'package:tutor/model/stats.dart';
import 'package:tutor/model/unlock_forecast.dart';
import 'package:tutor/progress/unlock_forecast.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/learn_bits.dart';
import 'package:tutor/ui/step_bar.dart';
import 'package:tutor/ui/unlock_month.dart';
import 'package:tutor/util/load_steps.dart';
import 'package:tutor/widgets/count_badge.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/date_num.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// Minutes one tap of − / + moves the simulation.
const int unlockSimStep = 5;

/// Days the list under the month shows: today and the next two weeks.
const int unlockListDays = 15;

/// Minutes the ledger paid per day; today's never below `credited_minutes`.
Map<String, int> paidByDay(Stats stats) => {
  for (final e in stats.days.entries) e.key: e.value.minutes,
  stats.today.day: math.max(
    stats.days[stats.today.day]?.minutes ?? 0,
    stats.today.creditedMinutes,
  ),
};

/// The Unlock forecast screen.
class UnlockScreen extends StatefulWidget {
  /// Creates the screen.
  const new({required this.services, super.key});

  /// Services.
  final TutorServices services;

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  late final Load<Stats?> _data = Load(
    Steps.stats,
    () => fetchStats(widget.services.client, widget.services.kv),
  );
  DateTime? _simDay;
  int _delta = 0;

  @override
  Widget build(BuildContext context) => AppPage(
    name: 'Unlock',

    body: FutureBuilder<Stats?>(
      future: _data.future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return StepCenter(_data.track);
        }
        if (snap.hasError) {
          return PageList(
            children: [
              CueChip(
                kind: CueKind.error,
                semanticLabel: 'Could not load: ${snap.error}',
              ),
            ],
          );
        }
        final stats = snap.data;
        final inputs = stats?.forecast;
        if (stats == null || inputs == null) {
          return const PageList(
            children: [
              SizedBox(
                height: 240,
                child: GlyphEmpty(
                  icon: Icons.lock_clock,
                  semanticLabel:
                      'No forecast yet. The PC sends one with its stats.',
                ),
              ),
            ],
          );
        }
        return PageList(children: _body(inputs, paidByDay(stats)));
      },
    ),
  );

  List<Widget> _body(UnlockInputs inputs, Map<String, int> paid) {
    final today = utcDayOf(inputs.day);
    final simDay = _simDay ?? today;
    final days = walkUnlock(
      inputs,
      sim: _delta == 0 ? null : (day: simDay, delta: _delta),
    );
    // The list keeps two weeks; the month grid shows the rest.
    final listed = days.take(unlockListDays).toList();
    final widest = listed.fold(1, (m, d) => d.quota > m ? d.quota : m);
    return [
      UnlockSummary(days: listed),
      const SizedBox(height: AppSpacing.sm),
      _simBar(simDay),
      const SizedBox(height: AppSpacing.sm),
      UnlockMonth(
        cells: monthCells(days: days, past: inputs.past, done: paid),
        selected: simDay,
        onTap: (day) => setState(() => _simDay = day),
      ),
      const SizedBox(height: AppSpacing.sm),
      for (final d in listed)
        UnlockRow(
          day: d,
          today: d.day == today,
          widest: widest,
          selected: d.day == simDay,
          onTap: () => setState(() => _simDay = d.day),
        ),
    ];
  }

  Widget _simBar(DateTime simDay) {
    final warn = _delta == 0 ? null : context.statusColors.warning;
    return Wrap(
      spacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SpokenLabel(
          semanticLabel: 'Simulate: tap a day, then add or take minutes',
          child: Icon(Icons.science_outlined, color: warn),
        ),
        GlyphButton(
          icon: Icons.remove,
          semanticLabel: '$unlockSimStep minutes fewer',
          onPressed: () => setState(() => _delta -= unlockSimStep),
        ),
        SpokenLabel(
          semanticLabel: 'Simulated ${signedNum(_delta)} minutes',
          child: Text(
            signedNum(_delta),
            style: TextStyle(fontWeight: FontWeight.w600, color: warn),
          ),
        ),
        GlyphButton(
          icon: Icons.add,
          semanticLabel: '$unlockSimStep minutes more',
          onPressed: () => setState(() => _delta += unlockSimStep),
        ),
        SpokenLabel(
          semanticLabel: 'On ${dateNum(simDay)}',
          child: GlyphStat(Icons.event, dateNum(simDay), color: warn),
        ),
        if (_delta != 0)
          GlyphButton(
            icon: Icons.restart_alt,
            semanticLabel: 'Clear the simulation',
            onPressed: () => setState(() => _delta = 0),
          ),
      ],
    );
  }
}

/// `+5`, `-10`, `0`.
String signedNum(int n) => n > 0 ? '+$n' : '$n';

/// The fortnight at a glance: own minutes asked in all, and the days the
/// bank pays in full.
class UnlockSummary extends StatelessWidget {
  /// Creates the summary.
  const new({required this.days, super.key});

  /// The projected days.
  final List<UnlockDay> days;

  @override
  Widget build(BuildContext context) {
    final total = days.fold(0, (s, d) => s + d.required);
    final free = days.where((d) => d.required == 0).length;
    return Wrap(
      spacing: AppSpacing.lg,
      runSpacing: AppSpacing.xs,
      children: [
        SpokenLabel(
          semanticLabel: '$total own minutes over ${days.length} days',
          child: GlyphStat(
            Icons.timer_outlined,
            minutesNum(total),
            size: AppTextSize.title,
          ),
        ),
        SpokenLabel(
          semanticLabel: '$free days the bank pays in full',
          child: GlyphStat(
            Icons.lock_open,
            '$free',
            size: AppTextSize.title,
            color: free > 0 ? context.statusColors.success : null,
          ),
        ),
      ],
    );
  }
}

/// One day: its date, a bar of the quota split into the bank's part and
/// the own minutes asked, the minutes asked, the carry and the bank after.
class UnlockRow extends StatelessWidget {
  /// Creates the row.
  const new({
    required this.day,
    required this.today,
    required this.widest,
    required this.selected,
    required this.onTap,
    super.key,
  });

  static const double _oneLine = 360;

  /// The projected day.
  final UnlockDay day;

  /// Whether it is today ([UnlockDay.required] is then what is left).
  final bool today;

  /// The largest quota shown: the full bar width.
  final int widest;

  /// The simulation's day.
  final bool selected;

  /// Picks it as the simulation's day.
  final VoidCallback onTap;

  String get _spoken {
    final sim = day.simulated == 0
        ? ''
        : ', simulated ${signedNum(day.simulated)}'
              '${day.unmet ? ', gate stays shut' : ''}';
    final semanticNeed = today ? _semanticStill : _semanticOpen;
    final semanticHead =
        '${dateNum(day.day)}: quota ${day.quota}, bank pays ${day.carry}';
    final semanticTail =
        '${day.required} $semanticNeed, bank after ${day.bank}$sim';
    return '$semanticHead, $semanticTail';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final needColor = day.unmet
        ? context.statusColors.danger
        : day.required == 0
        ? context.statusColors.success
        : null;
    final muted = scheme.onSurfaceVariant;
    return SpokenLabel(
      semanticLabel: _spoken,
      button: true,
      onTap: onTap,
      child: AppCard(
        onTap: onTap,
        selected: selected,
        margin: const EdgeInsets.only(bottom: AppSpacing.xs),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        // Too narrow for one line (a small window, WCAG 1.4.10): the numbers
        // wrap and the bar takes a line of its own.
        child: LayoutBuilder(
          builder: (context, box) {
            final date = SizedBox(
              width: 96,
              // Scales down (never overflows) under a large UI zoom.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      dateNum(day.day),
                      style: TextStyle(
                        fontWeight: today ? FontWeight.w700 : null,
                      ),
                    ),
                    if (today) ...[
                      const SizedBox(width: AppSpacing.xs),
                      const DueMark(DueKind.today),
                    ],
                  ],
                ),
              ),
            );
            final bar = QuotaBar(day: day, widest: widest);
            final numbers = [
              SizedBox(
                width: 64,
                child: GlyphStat(
                  day.unmet
                      ? Icons.lock
                      : day.required == 0
                      ? Icons.lock_open
                      : Icons.lock_clock,
                  '${day.required}',
                  color: needColor,
                  size: AppTextSize.title,
                ),
              ),
              SizedBox(
                width: 56,
                child: GlyphStat(
                  Icons.savings_outlined,
                  '${day.carry}',
                  color: muted,
                ),
              ),
              SizedBox(
                width: 56,
                child: GlyphStat(
                  Icons.account_balance_outlined,
                  '${day.bank}',
                  color: muted,
                ),
              ),
              SizedBox(
                width: 48,
                child: day.simulated == 0
                    ? null
                    : Text(
                        signedNum(day.simulated),
                        style: TextStyle(color: context.statusColors.warning),
                      ),
              ),
            ];
            if (box.maxWidth >= _oneLine) {
              return Row(
                children: [
                  date,
                  Expanded(child: bar),
                  const SizedBox(width: AppSpacing.sm),
                  ...numbers,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(children: [date, ...numbers]),
                bar,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The day's quota as a bar: the bank's minutes, then the own minutes
/// asked; the bar's length is the quota against the widest one shown.
class QuotaBar extends StatelessWidget {
  /// Creates the bar.
  const new({required this.day, required this.widest, super.key});

  /// The projected day.
  final UnlockDay day;

  /// The quota of a full-width bar.
  final int widest;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final own = day.quota - day.carry;
    return SizedBox(
      height: AppSpacing.md,
      child: Row(
        children: [
          if (day.carry > 0)
            Expanded(
              flex: day.carry,
              child: ColoredBox(color: context.statusColors.success),
            ),
          if (own > 0)
            Expanded(
              flex: own,
              child: ColoredBox(
                color: day.unmet ? context.statusColors.danger : scheme.primary,
              ),
            ),
          if (widest > day.quota) Spacer(flex: widest - day.quota),
        ],
      ),
    );
  }
}

// Only a screen reader says these.
const _semanticStill = 'still to do';
const _semanticOpen = 'to do';
