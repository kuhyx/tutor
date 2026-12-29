/// Paints a tutor's figure (DOCS-contract §8 `FIG`): grid and numbers, curves,
/// shapes, bars, and the labels last, moved apart where they would cover each
/// other. What has no value at the sliders' present values is left out.
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/figure/figure_expr.dart';
import 'package:tutor/model/figure.dart';

/// Digits after the point that tell values [step] apart.
int figureDigits(double step) =>
    math.max(0, -(math.log(step) / math.ln10 + 1e-9).floor());

/// The figure's colours: name -> (on a light ground, on a dark one).
const Map<String, (Color, Color)> _colors = {
  'blue': (Color(0xFF2F6DB5), Color(0xFF7FB2F0)),
  'red': (Color(0xFFC0392B), Color(0xFFF08A80)),
  'green': (Color(0xFF3B7D34), Color(0xFF8CCB7E)),
  'orange': (Color(0xFFB8600B), Color(0xFFF0A95A)),
  'purple': (Color(0xFF7A4BB0), Color(0xFFC3A0EE)),
  'teal': (Color(0xFF14797A), Color(0xFF6CCBCB)),
  'grey': (AppPalette.mutedOnLight, AppPalette.mutedOnDark),
};

// Kinds that take the next colour when the tutor names none; bars share the
// first one, the rest is drawn in the text's colour.
const _cycled = {'plot', 'path', 'polygon', 'circle', 'arrow'};

typedef _Label = ({
  String text,
  Offset at,
  Color color,
  bool centred,
  double width,
  Offset? away, // the side the label turns its back to
});

// The window on the canvas; with equal axes it shows more on one side.
class _Space {
  factory(Fig f, Rect plot) {
    var ((left, right), (bottom, top)) = (f.x, f.y);
    if (f.equal) {
      final (w, h) = (right - left, top - bottom);
      final scale = math.min(plot.width / w, plot.height / h);
      final dx = (plot.width / scale - w) / 2;
      final dy = (plot.height / scale - h) / 2;
      (left, right) = (left - dx, right + dx);
      (bottom, top) = (bottom - dy, top + dy);
    }
    return _Space._(plot, left, right, bottom, top);
  }

  const new _(this.plot, this.left, this.right, this.bottom, this.top);

  final Rect plot;
  final double left;
  final double right;
  final double bottom;
  final double top;

  double get perX => plot.width / (right - left);
  double get perY => plot.height / (top - bottom);

  // Null where a coordinate has no value; far away stays far, not endless.
  Offset? at((double, double) p) {
    final x = plot.left + (p.$1 - left) * perX;
    final y = plot.bottom - (p.$2 - bottom) * perY;
    if (x.isNaN || y.isNaN) return null;
    return Offset(x.clamp(-1e5, 1e5), y.clamp(-1e5, 1e5));
  }
}

/// The painter.
class FigurePainter extends CustomPainter {
  /// Creates the painter.
  const new({
    required this.figure,
    required this.env,
    required this.ink,
    required this.ground,
    required this.dark,
    required this.font,
    required this.scaler,
  });

  /// The figure.
  final Fig figure;

  /// The sliders' values.
  final Env env;

  /// The text's colour.
  final Color ink;

  /// What is behind the figure.
  final Color ground;

  /// Whether [ground] is dark.
  final bool dark;

  /// The style of the labels; their colour is the item's.
  final TextStyle? font;

  /// The learner's text size.
  final TextScaler scaler;

  static const _samples = 480;

  Color _named(String name) {
    final (onLight, onDark) = _colors[name] ?? _colors['blue']!;
    return dark ? onDark : onLight;
  }

  TextPainter _text(String s, Color color, [double width = double.infinity]) =>
      TextPainter(
        text: TextSpan(
          text: s,
          style: (font ?? const TextStyle()).copyWith(
            color: color,
            fontSize: AppTextSize.caption,
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout(maxWidth: width);

  @override
  void paint(Canvas canvas, Size size) {
    final margin = figure.axes
        ? EdgeInsets.fromLTRB(scaler.scale(32), 10, 10, scaler.scale(20))
        : const EdgeInsets.all(6);
    final space = _Space(figure, margin.deflateRect(Offset.zero & size));
    if (space.plot.width < 1 || space.plot.height < 1) return;
    final slot = _barSlot(space);
    if (figure.axes) _axes(canvas, space, numberX: slot == null);
    canvas
      ..save()
      ..clipRect(space.plot);
    final labels = <_Label>[];
    final filled = <Path>[];
    var next = 0;
    for (final item in figure.items) {
      final color = item.color.isNotEmpty
          ? _named(item.color)
          : _cycled.contains(item.kind)
          ? _named(_colors.keys.elementAt(next++ % (_colors.length - 1)))
          : item.kind == 'bar'
          ? _named('blue')
          : ink;
      _item(canvas, space, item, color, labels, filled, slot ?? 0);
    }
    canvas.restore();
    _place(canvas, Offset.zero & size, labels, filled);
  }

  // The room of one bar; null without bars.
  double? _barSlot(_Space s) {
    final xs = [
      for (final i in figure.items)
        if (i.kind == 'bar')
          for (final (x, _) in i.at) x(env),
    ]..sort();
    if (xs.isEmpty) return null;
    var gap = (s.right - s.left) / 5;
    for (var i = 1; i < xs.length; i++) {
      final d = xs[i] - xs[i - 1];
      if (d > 0) gap = math.min(gap, d);
    }
    return gap * s.perX;
  }

  void _axes(Canvas canvas, _Space s, {required bool numberX}) {
    final plot = s.plot;
    final thin = Paint()..color = ink.withValues(alpha: 0.12);
    final axis = Paint()
      ..color = ink.withValues(alpha: 0.6)
      ..strokeWidth = 1.5;
    final muted = ink.withValues(alpha: 0.75);
    if (numberX) {
      for (final (v, text) in _ticks(s.left, s.right, plot.width / 52)) {
        final x = s.at((v, s.bottom))!.dx;
        canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), thin);
        final tp = _text(text, muted);
        tp.paint(canvas, Offset(x - tp.width / 2, plot.bottom + 3));
      }
    }
    for (final (v, text) in _ticks(s.bottom, s.top, plot.height / 36)) {
      final y = s.at((s.left, v))!.dy;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), thin);
      final tp = _text(text, muted);
      tp.paint(canvas, Offset(plot.left - 5 - tp.width, y - tp.height / 2));
    }
    final zero = s.at((0, 0))!;
    if (s.bottom <= 0 && s.top >= 0) {
      canvas.drawLine(
        Offset(plot.left, zero.dy),
        Offset(plot.right, zero.dy),
        axis,
      );
    }
    if (s.left <= 0 && s.right >= 0) {
      canvas.drawLine(
        Offset(zero.dx, plot.top),
        Offset(zero.dx, plot.bottom),
        axis,
      );
    }
  }

  // Round numbers from [low] to [high], about [many] of them.
  Iterable<(double, String)> _ticks(double low, double high, double many) {
    final rough = (high - low) / math.max(many, 2);
    final ten = math.pow(10, (math.log(rough) / math.ln10).floor()).toDouble();
    final step = ten * [1, 2, 5, 10].firstWhere((m) => m * ten >= rough);
    final digits = figureDigits(step);
    return [
      for (var i = (low / step - 1e-6).ceil(); i * step <= high + 1e-9; i++)
        (i * step, (i * step).toStringAsFixed(digits)),
    ];
  }

  void _item(
    Canvas canvas,
    _Space s,
    FigItem item,
    Color color,
    List<_Label> labels,
    List<Path> filled,
    double slot,
  ) {
    final fill = Paint()..color = color.withValues(alpha: 0.22);
    final solid = Paint()..color = color;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    void stroke(Path p) => canvas.drawPath(item.dashed ? _dashes(p) : p, line);
    void label(
      Offset at, {
      bool centred = false,
      double width = 160,
      Offset? away,
    }) {
      if (item.label.isEmpty || !s.plot.inflate(2).contains(at)) return;
      labels.add((
        text: item.label,
        at: at,
        color: color,
        centred: centred,
        width: width,
        away: away,
      ));
    }

    if (item.curve != null) {
      final (path, area, end) = _curve(s, item);
      if (item.fill) canvas.drawPath(area, fill);
      stroke(path);
      if (end != null) label(end);
      return;
    }
    final at = [for (final (x, y) in item.at) ?s.at((x(env), y(env)))];
    if (at.length != item.at.length) return; // no value here
    switch (item.kind) {
      case 'point':
        for (final p in at) {
          canvas.drawCircle(p, 4.5, solid);
        }
        label(at.first, away: s.plot.center);
      case 'line':
        stroke(Path()..addPolygon(at, false));
        final middle = (at.length - 1) ~/ 2;
        label((at[middle] + at[middle + 1]) / 2);
      case 'arrow':
        final way = at[1] - at[0];
        if (way.distance < 1) return;
        final back = way / way.distance * math.min(10, way.distance);
        final side = Offset(-back.dy, back.dx) * 0.45;
        stroke(Path()..addPolygon([at[0], at[1] - back * 0.7], false));
        canvas.drawPath(
          Path()..addPolygon([
            at[1],
            at[1] - back + side,
            at[1] - back - side,
          ], true),
          solid,
        );
        label(at[1], away: at[0]);
      case 'polygon':
        final path = Path()..addPolygon(at, true);
        if (item.fill) {
          canvas.drawPath(path, fill);
          filled.add(path);
        }
        stroke(path);
        label(at.reduce((a, b) => a + b) / at.length.toDouble(), centred: true);
      case 'circle':
        final r = item.r(env).abs();
        if (!r.isFinite) return;
        final path = Path()
          ..addOval(
            Rect.fromCenter(
              center: at.first,
              width: 2 * r * s.perX,
              height: 2 * r * s.perY,
            ),
          );
        if (item.fill) {
          canvas.drawPath(path, fill);
          filled.add(path);
        }
        stroke(path);
        label(at.first - Offset(0, r * s.perY));
      case 'angle':
        _angle(at, stroke, label);
      case 'text':
        label(at.first, centred: true);
      case 'bar':
        final zero = s.at((0, 0))!.dy;
        for (final p in at) {
          final bar = Rect.fromLTRB(
            p.dx - slot * 0.35,
            math.min(p.dy, zero),
            p.dx + slot * 0.35,
            math.max(p.dy, zero),
          );
          canvas.drawRect(bar, solid);
        }
        final off = _text(item.label, color, slot).height / 2 + 3;
        label(
          at.first + Offset(0, at.first.dy <= zero ? -off : off),
          centred: true,
          width: slot,
        );
    }
  }

  // The curve, the area under it (to y = 0; a path closes on itself) and its
  // last point in the window. It breaks where it has no value or leaps from
  // one side of the window to the other (tan, 1/x).
  (Path, Path, Offset?) _curve(_Space s, FigItem item) {
    final (from, to) = (item.from(env), item.to(env));
    final (path, area) = (Path(), Path());
    Offset? before;
    Offset? end;
    final run = <Offset>[];
    void close() {
      if (run.length > 1) {
        path.addPolygon(run, false);
        final zero = s.at((0, 0))!.dy;
        area.addPolygon([
          ...run,
          if (item.kind == 'plot') ...[
            Offset(run.last.dx, zero),
            Offset(run.first.dx, zero),
          ],
        ], true);
      }
      run.clear();
    }

    for (var i = 0; i <= _samples; i++) {
      final v = from + (to - from) * i / _samples;
      final p = s.at(item.curve!(env, v));
      final leap =
          p != null &&
          before != null &&
          math.min(p.dy, before.dy) < s.plot.top &&
          math.max(p.dy, before.dy) > s.plot.bottom;
      if (p == null || leap) close();
      if (p != null) {
        run.add(p);
        if (s.plot.contains(p)) end = p;
      }
      before = p;
    }
    close();
    return (path, area, end);
  }

  // An arc between the two sides, a small square when they stand straight.
  void _angle(
    List<Offset> at,
    void Function(Path) stroke,
    void Function(Offset, {bool centred}) label,
  ) {
    final (a, b) = (at[0] - at[1], at[2] - at[1]);
    if (a.distance < 1 || b.distance < 1) return;
    final r = math.min(22, 0.6 * math.min(a.distance, b.distance)).toDouble();
    var sweep = (b.direction - a.direction) % (2 * math.pi);
    if (sweep > math.pi) sweep -= 2 * math.pi;
    final middle = a.direction + sweep / 2;
    if ((sweep.abs() - math.pi / 2).abs() < 0.01) {
      final (u, w) = (a / a.distance * r * 0.6, b / b.distance * r * 0.6);
      stroke(Path()..addPolygon([at[1] + u, at[1] + u + w, at[1] + w], false));
    } else {
      final round = Rect.fromCircle(center: at[1], radius: r);
      stroke(Path()..addArc(round, a.direction, sweep));
    }
    // A narrow angle has room for its label only further out.
    final room = math.min(70, 13 / math.sin(sweep.abs() / 2 + 0.01));
    final out = math.max(r + 14, room).toDouble();
    label(at[1] + Offset.fromDirection(middle, out), centred: true);
  }

  Path _dashes(Path solid) {
    final out = Path();
    for (final part in solid.computeMetrics()) {
      for (var d = 0.0; d < part.length; d += 9) {
        out.addPath(part.extractPath(d, d + 5), Offset.zero);
      }
    }
    return out;
  }

  // Each label takes the first free spot around its anchor, on a plate of the
  // ground's colour; one written in the middle of a filled box needs none.
  void _place(Canvas canvas, Rect all, List<_Label> labels, List<Path> filled) {
    final taken = <Rect>[];
    for (final l in labels) {
      final tp = _text(l.text, l.color, math.min(l.width, all.width));
      final (w, h) = (tp.width, tp.height);
      final middle = l.at - Offset(w / 2, h / 2);
      final corners = [
        l.at + Offset(7, -h - 3),
        l.at + Offset(-w - 7, -h - 3),
        l.at + const Offset(7, 3),
        l.at + Offset(-w - 7, 3),
      ];
      if (l.away case final away?) {
        double far(Offset spot) => (tp.size.center(spot) - away).distance;
        corners.sort((a, b) => far(b).compareTo(far(a)));
      }
      final spots = [
        if (l.centred) middle,
        ...corners,
        middle - Offset(0, h + 4),
        middle + Offset(0, h + 4),
      ];
      final boxes = [
        for (final spot in spots)
          Offset(
                spot.dx.clamp(all.left, math.max(all.left, all.right - w)),
                spot.dy.clamp(all.top, math.max(all.top, all.bottom - h)),
              ) &
              tp.size,
      ];
      final box = boxes.firstWhere(
        (b) => !taken.any(b.overlaps),
        orElse: () => boxes.first,
      );
      taken.add(box);
      final boxed =
          l.centred &&
          filled.any(
            (f) => f.contains(box.topLeft) && f.contains(box.bottomRight),
          );
      if (!boxed) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(box.inflate(2), const Radius.circular(3)),
          Paint()..color = ground.withValues(alpha: 0.78),
        );
      }
      tp.paint(canvas, box.topLeft);
    }
  }

  @override
  bool shouldRepaint(FigurePainter old) => true;
}
