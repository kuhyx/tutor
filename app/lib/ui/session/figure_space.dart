/// Where a figure's window lies on the canvas.
library;

import 'dart:math' as math;
import 'dart:ui';

import 'package:tutor/model/figure.dart';

/// The window on the canvas; with equal axes it shows more on one side.
class FigureSpace {
  /// The window of [f] on [plot].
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
    return FigureSpace._(plot, left, right, bottom, top);
  }

  const new _(this.plot, this.left, this.right, this.bottom, this.top);

  /// The part of the canvas that shows the window.
  final Rect plot;

  /// The lowest x shown.
  final double left;

  /// The highest x shown.
  final double right;

  /// The lowest y shown.
  final double bottom;

  /// The highest y shown.
  final double top;

  /// Pixels per unit of x.
  double get perX => plot.width / (right - left);

  /// Pixels per unit of y.
  double get perY => plot.height / (top - bottom);

  /// Where [p] is on the canvas. Null where a coordinate has no value; far
  /// away stays far, not endless.
  Offset? at((double, double) p) {
    final x = plot.left + (p.$1 - left) * perX;
    final y = plot.bottom - (p.$2 - bottom) * perY;
    if (x.isNaN || y.isNaN) return null;
    return Offset(x.clamp(-1e5, 1e5), y.clamp(-1e5, 1e5));
  }
}
