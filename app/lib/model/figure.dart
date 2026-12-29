/// A figure a tutor message or a card carries (`FIG`, DOCS-contract §8): a
/// window, items and sliders. The server checked it (`tutor/figure.py`); what
/// is unsound here all the same is left out, never an error.
library;

import 'package:tutor/figure/figure_expr.dart';
import 'package:tutor/model/json.dart';

double? _finite(Object? v) => v is num && v.isFinite ? v.toDouble() : null;

String _text(Object? v) => v is String ? v : '';

(double, double)? _range(Object? v) => switch (v) {
  [final a, final b] => switch ((_finite(a), _finite(b))) {
    (final low?, final high?) when low < high => (low, high),
    _ => null,
  },
  _ => null,
};

// A number, or an expression of the sliders (and of x or t in a curve).
Expr? _expr(Object? v, Set<String> names) {
  if (v is! String) {
    final value = _finite(v);
    return value == null ? null : (_) => value;
  }
  try {
    return parseExpr(v, names);
  } on FormatException {
    return null; // the server refuses these: an item from a newer server
  }
}

/// A slider: its name works in every coordinate of the figure.
class FigParam {
  /// Creates the slider.
  const new({
    required this.name,
    required this.label,
    required this.min,
    required this.max,
    required this.value,
  });

  /// Parses one; null when it is not sound.
  static FigParam? parse(Object? v) {
    if (v is! Map) return null;
    final (name, range) = (v['name'], _range([v['min'], v['max']]));
    if (name is! String || range == null) return null;
    final (low, high) = range;
    final label = _text(v['label']);
    return FigParam(
      name: name,
      label: label.isEmpty ? name : label,
      min: low,
      max: high,
      value: (_finite(v['value']) ?? low).clamp(low, high),
    );
  }

  /// The name in the expressions.
  final String name;

  /// What the learner reads.
  final String label;

  /// Lowest value.
  final double min;

  /// Highest value.
  final double max;

  /// First value.
  final double value;
}

/// One thing drawn.
class FigItem {
  const new _({
    required this.kind,
    required this.at,
    required this.curve,
    required this.from,
    required this.to,
    required this.r,
    required this.label,
    required this.color,
    required this.dashed,
    required this.fill,
  });

  /// Parses one over the slider [names]; null when it cannot be drawn.
  static FigItem? parse(Object? v, Set<String> names) {
    if (v is! Map) return null;
    final kind = v['kind'];
    final over = {'plot': 'x', 'path': 't'}[kind];
    final at = <(Expr, Expr)>[];
    for (final p in v['at'] is List ? v['at'] as List : const <Object?>[]) {
      if (p is! List || p.length != 2) return null;
      final (x, y) = (_expr(p[0], names), _expr(p[1], names));
      if (x == null || y == null) return null;
      at.add((x, y));
    }
    final inside = {...names, ?over};
    final main = over == null ? null : _expr(v['expr'], inside);
    final other = _expr(v['expr_y'] ?? 0, inside);
    final from = _expr(v['from'] ?? 0, names);
    final to = _expr(v['to'] ?? 1, names);
    final r = _expr(v['r'] ?? 1, names);
    if (other == null || from == null || to == null || r == null) return null;
    if (over == null ? at.length < (_least[kind] ?? 1 << 30) : main == null) {
      return null;
    }
    return FigItem._(
      kind: '$kind',
      at: at,
      curve: main == null || over == null
          ? null
          : (env, s) {
              final inner = {...env, over: s};
              return over == 'x'
                  ? (s, main(inner))
                  : (main(inner), other(inner));
            },
      from: from,
      to: to,
      r: r,
      label: _text(v['label']),
      color: _text(v['color']),
      dashed: v['dashed'] == true,
      fill: v['fill'] == true,
    );
  }

  // The fewest points each kind needs; a kind not here is not drawn.
  static const _least = {
    'point': 1,
    'line': 2,
    'arrow': 2,
    'polygon': 3,
    'circle': 1,
    'angle': 3,
    'text': 1,
    'bar': 1,
  };

  /// `plot`, `path`, `point`, `line`, ...
  final String kind;

  /// Its points.
  final List<(Expr, Expr)> at;

  /// A curve's point at a value of x or t; null for the other kinds.
  final (double, double) Function(Env env, double s)? curve;

  /// Where a curve starts.
  final Expr from;

  /// Where a curve ends.
  final Expr to;

  /// A circle's radius.
  final Expr r;

  /// Plain text beside it; may be empty.
  final String label;

  /// `blue`, `red`, ...; empty = the app picks.
  final String color;

  /// Drawn dashed.
  final bool dashed;

  /// Filled, not just outlined.
  final bool fill;
}

/// A figure.
class Fig {
  const new _(this._json, this.title, this.x, this.y, this.params, this.items);

  /// Parses a `FIG`; null when nothing of it can be drawn.
  static Fig? parse(Object? v) {
    if (v is! Map) return null;
    final (x, y) = (_range(v['x']), _range(v['y']));
    final (params, items) = (v['params'], v['items']);
    if (x == null || y == null || items is! List) return null;
    final sliders = [
      if (params is List)
        for (final p in params) ?FigParam.parse(p),
    ];
    final names = {for (final p in sliders) p.name};
    final drawn = [for (final i in items) ?FigItem.parse(i, names)];
    if (drawn.isEmpty) return null;
    final json = v.cast<String, Object?>();
    return Fig._(json, _text(v['title']), x, y, sliders, drawn);
  }

  final Map<String, Object?> _json;

  /// What it shows, in a few words.
  final String title;

  /// The window's left and right.
  final (double, double) x;

  /// The window's bottom and top.
  final (double, double) y;

  /// The sliders.
  final List<FigParam> params;

  /// What is drawn, in order.
  final List<FigItem> items;

  /// Whether the axes and their numbers show.
  bool get axes => _json['axes'] == true;

  /// Whether both axes have one scale, so angles and circles look right.
  bool get equal => _json['equal'] == true;

  /// The sliders' first values.
  Env get start => {for (final p in params) p.name: p.value};

  /// Wire form.
  Json toJson() => _json;
}
