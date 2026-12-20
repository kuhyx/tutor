/// Stats charts drawn with CustomPaint (no chart package): stacked bars,
/// a proportion strip and the calendar heatmap. Labels are digits only.
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/progress/anki_stats.dart';

/// Stacked bars: per bar, one value per series (bottom first).
class StatBars extends StatelessWidget {
  /// Creates the chart.
  const new({
    required this.bars,
    required this.colors,
    required this.semanticLabel,
    this.labels = const [],
    this.height = 160,
    super.key,
  });

  /// Per bar, its stacked values.
  final List<List<int>> bars;

  /// Per series.
  final List<Color> colors;

  /// Per bar, its x label (painted where there is room).
  final List<String> labels;

  /// What a screen reader says.
  final String semanticLabel;

  /// Chart height.
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: semanticLabel,
      child: SizedBox(
        height: height,
        child: CustomPaint(
          size: Size.infinite,
          painter: _BarsPainter(
            bars: bars,
            colors: colors,
            labels: labels,
            grid: scheme.outlineVariant,
            text: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

TextPainter _text(String s, Color color) => TextPainter(
  text: TextSpan(
    text: s,
    style: TextStyle(color: color, fontSize: AppTextSize.caption),
  ),
  textDirection: TextDirection.ltr,
)..layout();

class _BarsPainter extends CustomPainter {
  new({
    required this.bars,
    required this.colors,
    required this.labels,
    required this.grid,
    required this.text,
  });

  final List<List<int>> bars;
  final List<Color> colors;
  final List<String> labels;
  final Color grid;
  final Color text;

  static const _l = 36.0;
  static const _r = 4.0;
  static const _t = 8.0;
  static const _b = 20.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    final totals = [for (final b in bars) b.fold(0, (a, v) => a + v)];
    final top = math.max(1, totals.reduce(math.max)).toDouble();
    final plot = size.height - _t - _b;
    final step = (size.width - _l - _r) / bars.length;
    double y(num v) => _t + plot * (1 - v / top);
    final line = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final v in {0, (top / 2).round(), top.round()}) {
      canvas.drawLine(Offset(_l, y(v)), Offset(size.width - _r, y(v)), line);
      final tp = _text('$v', text);
      tp.paint(canvas, Offset(_l - 4 - tp.width, y(v) - tp.height / 2));
    }
    final gap = step > 4 ? 1.0 : 0.0;
    for (final (i, bar) in bars.indexed) {
      var base = 0;
      for (final (s, v) in bar.indexed) {
        if (v == 0) continue;
        canvas.drawRect(
          Rect.fromLTRB(
            _l + step * i + gap,
            y(base + v),
            _l + step * (i + 1) - gap,
            y(base),
          ),
          Paint()..color = colors[s % colors.length],
        );
        base += v;
      }
    }
    // x labels left to right, each only where it does not overlap the last.
    var free = _l - 8;
    for (final (i, s) in labels.indexed) {
      final tp = _text(s, text);
      final x = _l + step * (i + 0.5) - tp.width / 2;
      if (x < free || x + tp.width > size.width) continue;
      tp.paint(canvas, Offset(x, size.height - _b + 4));
      free = x + tp.width + 6;
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.bars != bars || old.labels != labels || old.colors != colors;
}

/// One strip split in proportion to [values] (a share bar).
class ShareStrip extends StatelessWidget {
  /// Creates the strip.
  const new({required this.values, required this.colors, super.key});

  /// Per part.
  final List<int> values;

  /// Per part.
  final List<Color> colors;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(AppRadius.sm),
    child: SizedBox(
      height: 12,
      child: Row(
        children: [
          if (values.every((v) => v == 0))
            Expanded(
              child: ColoredBox(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          for (final (i, v) in values.indexed)
            if (v > 0)
              Expanded(
                flex: v,
                child: ColoredBox(color: colors[i]),
              ),
        ],
      ),
    ),
  );
}

/// The calendar: a column per week (Monday on top), a cell per day from
/// [from] to [to], darker the more entries [days] holds that day.
class StatHeatmap extends StatelessWidget {
  /// Creates the heatmap.
  const new({
    required this.days,
    required this.from,
    required this.to,
    required this.semanticLabel,
    super.key,
  });

  /// Entries per day number.
  final Map<int, int> days;

  /// First day shown.
  final int from;

  /// Last day shown (today).
  final int to;

  /// What a screen reader says.
  final String semanticLabel;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Weeks start on Monday; the first column starts on [from]'s Monday.
      final start = from - (dateOfDay(from).weekday - 1);
      final weeks = (to - start) ~/ 7 + 1;
      final cell = math.min(16, box.maxWidth / weeks).toDouble();
      return Semantics(
        label: semanticLabel,
        child: SizedBox(
          height: cell * 7,
          width: cell * weeks,
          child: CustomPaint(
            painter: _HeatPainter(
              days: days,
              start: start,
              from: from,
              to: to,
              cell: cell,
              empty: Theme.of(context).colorScheme.outlineVariant
                  .withValues(alpha: 0.5),
              mark: AppPalette.accent,
              today: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      );
    },
  );
}

class _HeatPainter extends CustomPainter {
  new({
    required this.days,
    required this.start,
    required this.from,
    required this.to,
    required this.cell,
    required this.empty,
    required this.mark,
    required this.today,
  });

  final Map<int, int> days;
  final int start;
  final int from;
  final int to;
  final double cell;
  final Color empty;
  final Color mark;
  final Color today;

  @override
  void paint(Canvas canvas, Size size) {
    final top = math.max(1, days.values.fold(0, math.max));
    final pad = cell > 6 ? 1.5 : 0.5;
    for (var d = from; d <= to; d++) {
      final i = d - start;
      final rect = Rect.fromLTWH(
        (i ~/ 7) * cell + pad,
        (i % 7) * cell + pad,
        cell - 2 * pad,
        cell - 2 * pad,
      );
      final n = days[d] ?? 0;
      // Four steps of shade, as Anki's calendar.
      final level = n == 0 ? 0 : (4 * n / top).ceil().clamp(1, 4);
      canvas.drawRect(
        rect,
        Paint()..color = level == 0 ? empty : mark.withValues(alpha: level / 4),
      );
      if (d == to) {
        canvas.drawRect(
          rect,
          Paint()
            ..color = today
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_HeatPainter old) =>
      old.days != days || old.from != from || old.to != to || old.cell != cell;
}
