/// The Stats screen's sections: glyph + number tiles, Anki's tables and
/// the histograms. Every word is a spoken label; only digits are painted.
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/progress/anki_stats.dart';
import 'package:tutor/ui/learn_tiles.dart';
import 'package:tutor/ui/review_answer.dart';
import 'package:tutor/ui/stats_charts.dart';
import 'package:tutor/widgets/count_badge.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// Per [EntryKind]: glyph, spoken name, tint.
const List<IconData> kindIcons = [
  Icons.school_outlined,
  Icons.eco_outlined,
  Icons.park_outlined,
];

/// Spoken names of [kindIcons].
const kindNames = ['Learned', 'Young', 'Mature'];

/// Tints of [kindIcons].
List<Color> kindColors(BuildContext context) => [
  context.statusColors.warning,
  _youngColor(context),
  context.statusColors.success,
];

/// A success shade set apart from mature; towards the text colour, so it
/// keeps its contrast in both themes.
Color _youngColor(BuildContext context) => Color.lerp(
  context.statusColors.success,
  Theme.of(context).colorScheme.onSurface,
  0.35,
)!;

/// The four rating tints, Again..Easy.
List<Color> gradeColors(BuildContext context) => [
  for (final g in Grade.values) gradeTint(context, g),
];

/// `n%` or `-`.
String pct(int? p) => p == null ? '-' : '$p%';

/// A number with at most one decimal.
String num1(double v) =>
    v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

/// A glyph + number tile; [semanticLabel] is spoken.
class StatTile extends StatelessWidget {
  /// Creates the tile.
  const new(
    this.icon,
    this.value, {
    required this.semanticLabel,
    this.color,
    super.key,
  });

  /// The glyph.
  final IconData icon;

  /// Spoken name.
  final String semanticLabel;

  /// Painted value (digits).
  final String value;

  /// Tint.
  final Color? color;

  @override
  Widget build(BuildContext context) => AppCard(
    padding: EdgeInsets.zero,

    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: SpokenLabel(
        semanticLabel: '$semanticLabel: $value',
        child: GlyphStat(
          icon,
          value,
          color: color,
          size: Theme.of(context).textTheme.titleMedium?.fontSize,
        ),
      ),
    ),
  );
}

/// [tiles] in a wrapping row.
Widget tileWrap(List<Widget> tiles) => Padding(
  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
  child: Wrap(
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.sm,
    children: tiles,
  ),
);

/// Anki's Today.
List<Widget> todaySection(BuildContext context, TodayStats t) => [
  const LearnHeader(Icons.today, semanticLabel: 'Today'),
  tileWrap([
    StatTile(Icons.style_outlined, semanticLabel: 'Studied', '${t.cards}'),
    StatTile(kindIcons[0], semanticLabel: 'Learned', '${t.learned}'),
    StatTile(Icons.repeat, semanticLabel: 'Reviews', '${t.reviews.total}'),
    StatTile(
      gradeIcon(Grade.again),
      semanticLabel: 'Again',
      '${t.reviews.failed}',
      color: gradeTint(context, Grade.again),
    ),
    StatTile(
      Icons.check_circle_outline,
      semanticLabel: 'Correct',
      pct(t.reviews.percent),
    ),
    StatTile(kindIcons[2], semanticLabel: 'Mature', pct(t.mature.percent)),
    StatTile(Icons.timer_outlined, semanticLabel: 'Minutes', '${t.minutes}'),
  ]),
];

/// Card counts: a share strip and a tile per state.
List<Widget> countsSection(BuildContext context, CardCounts c) {
  const icons = [
    Icons.fiber_new_outlined,
    Icons.school_outlined,
    Icons.eco_outlined,
    Icons.park_outlined,
    Icons.pause_circle_outline,
    Icons.flag_outlined,
  ];
  const names = ['New', 'Learning', 'Young', 'Mature', 'Suspended', 'Flagged'];
  final colors = [
    Theme.of(context).colorScheme.primary,
    context.statusColors.warning,
    _youngColor(context),
    context.statusColors.success,
    Theme.of(context).colorScheme.onSurfaceVariant,
    context.statusColors.danger,
  ];
  return [
    LearnHeader(Icons.style_outlined, semanticLabel: 'Cards: ${c.total}'),
    ShareStrip(values: c.all, colors: colors),
    const SizedBox(height: AppSpacing.sm),
    tileWrap([
      for (final (i, n) in c.all.indexed)
        StatTile(icons[i], semanticLabel: names[i], '$n', color: colors[i]),
    ]),
  ];
}

/// Anki's True retention table.
class RetentionTable extends StatelessWidget {
  /// Creates the table.
  const new(this.rows, {super.key});

  /// Per span.
  final Map<RetentionSpan, RetentionRow> rows;

  static const Map<RetentionSpan, IconData> _spanIcons = {
    RetentionSpan.today: Icons.today,
    RetentionSpan.yesterday: Icons.history,
    RetentionSpan.week: Icons.view_week_outlined,
    RetentionSpan.month: Icons.calendar_view_month,
    RetentionSpan.year: Icons.calendar_today,
    RetentionSpan.all: Icons.all_inclusive,
  };

  static DataColumn _col(IconData icon, String label) => DataColumn(
    label: SpokenLabel(semanticLabel: label, child: Icon(icon)),
    numeric: true,
  );

  static DataCell _cell(PassFail p, String what) => DataCell(
    SpokenLabel(
      semanticLabel: '$what ${pct(p.percent)}, ${p.passed} of ${p.total}',
      child: Text(
        p.total == 0 ? '-' : '${pct(p.percent)} ${p.passed}/${p.total}',
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: DataTable(
      columnSpacing: AppSpacing.md,
      columns: [
        _col(Icons.date_range, 'Span'),
        _col(kindIcons[1], 'Young'),
        _col(kindIcons[2], 'Mature'),
        _col(Icons.functions, 'Total'),
      ],
      rows: [
        for (final MapEntry(key: span, value: r) in rows.entries)
          DataRow(
            cells: [
              DataCell(
                SpokenLabel(
                  semanticLabel: span.name,
                  child: Icon(_spanIcons[span]),
                ),
              ),
              _cell(r.young, '${span.name} young'),
              _cell(r.mature, '${span.name} mature'),
              _cell(r.young + r.mature, '${span.name} total'),
            ],
          ),
      ],
    ),
  );
}

/// Anki's Answer buttons: per young/mature, a share strip by rating and
/// the counts.
List<Widget> buttonsSection(
  BuildContext context,
  Map<EntryKind, List<int>> buttons,
) => [
  const LearnHeader(Icons.touch_app_outlined, semanticLabel: 'Answers'),
  for (final MapEntry(key: kind, value: n) in buttons.entries) ...[
    Row(
      children: [
        SpokenLabel(
          semanticLabel: kindNames[kind.index],
          child: Icon(
            kindIcons[kind.index],
            color: kindColors(context)[kind.index],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: ShareStrip(values: n, colors: gradeColors(context)),
        ),
      ],
    ),
    tileWrap([
      // Hard and Easy: only in a period with old reviews that have them.
      for (final g in Grade.values)
        if (Grade.choices.contains(g) || n[g.value - 1] > 0)
          StatTile(
            gradeIcon(g),
            semanticLabel: '${kindNames[kind.index]} ${gradeLabel(g)}',
            '${n[g.value - 1]}',
            color: gradeTint(context, g),
          ),
      StatTile(
        Icons.check_circle_outline,
        semanticLabel: '${kindNames[kind.index]} correct',
        pct(PassFail(passed: n[1] + n[2] + n[3], failed: n[0]).percent),
      ),
    ]),
  ],
];

/// A histogram with its mean as a tile.
List<Widget> histogramSection(
  BuildContext context,
  IconData icon,
  Histogram h, {
  required String semanticLabel,
  required String mean,
}) => [
  LearnHeader(icon, semanticLabel: '$semanticLabel, ${h.total} cards'),
  StatBars(
    bars: [
      for (final c in h.counts) [c],
    ],
    colors: [Theme.of(context).colorScheme.primary],
    labels: h.labels,
    semanticLabel: [
      '$semanticLabel:',
      for (final (i, c) in h.counts.indexed) '${h.labels[i]} $c,',
    ].join(' '),
    height: 140,
  ),
  const SizedBox(height: AppSpacing.sm),
  tileWrap([
    StatTile(Icons.functions, semanticLabel: '$semanticLabel mean', mean),
  ]),
];
