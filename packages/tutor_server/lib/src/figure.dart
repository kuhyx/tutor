/// A `figure`: a graph, a chart or a drawing that the app draws itself.
///
/// The model writes a small closed spec (DOCS-contract-session.md "figure"),
/// never markup or code: a window, items, and up to four sliders whose names
/// may stand in any coordinate. [checkFigure] keeps what can be drawn and says
/// what is wrong with the rest, in words that go back to the tutor.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

const _maxItems = 40;
const _maxPoints = 60;
const _maxParams = 4;
const _maxTitle = 200;
const _maxLabel = 80;
const _samples = 16;
const _colors = ['blue', 'red', 'green', 'orange', 'purple', 'teal', 'grey'];

/// How many points `at` holds for each kind, fewest and most.
const Map<String, (int, int)> _kinds = {
  'plot': (0, 0),
  'path': (0, 0),
  'point': (1, _maxPoints),
  'line': (2, _maxPoints),
  'arrow': (2, 2),
  'polygon': (3, _maxPoints),
  'circle': (1, 1),
  'angle': (3, 3),
  'text': (1, 1),
  'bar': (1, _maxPoints),
};

/// The curves, and the name that their expressions run over.
const _curves = {'plot': 'x', 'path': 't'};
final _name = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,19}$');

const Json _text = {'type': 'string'};
const Json _real = {'type': 'number'};
const Json _flag = {'type': 'boolean'};
const Json _place = {
  'anyOf': [_real, _text],
};
const Json _window = {'type': 'array', 'items': _real};
const Json _itemSchema = {
  'type': 'object',
  'properties': {
    'kind': {
      'type': 'string',
      'enum': [
        'plot', 'path', 'point', 'line', 'arrow', 'polygon', 'circle', //
        'angle', 'text', 'bar',
      ],
    },
    'at': {
      'type': 'array',
      'items': {'type': 'array', 'items': _place},
    },
    'expr': _text,
    'expr_y': _text,
    'from': _place,
    'to': _place,
    'r': _place,
    'label': _text,
    'color': {'type': 'string', 'enum': _colors},
    'dashed': _flag,
    'fill': _flag,
  },
  'required': ['kind'],
  'additionalProperties': false,
};
const Json _paramSchema = {
  'type': 'object',
  'properties': {
    'name': _text,
    'label': _text,
    'min': _real,
    'max': _real,
    'value': _real,
  },
  'required': ['name', 'min', 'max', 'value'],
  'additionalProperties': false,
};

/// What a reply may hold as its `figure`.
const Json figureSchema = {
  'type': 'object',
  'properties': {
    'title': _text,
    'x': _window,
    'y': _window,
    'axes': _flag,
    'equal': _flag,
    'params': {'type': 'array', 'items': _paramSchema},
    'items': {'type': 'array', 'items': _itemSchema},
  },
  'required': ['title', 'x', 'y', 'axes', 'equal', 'params', 'items'],
  'additionalProperties': false,
};

/// What cannot be drawn, and why; the text goes back to the tutor.
class _FigureError implements Exception {
  const new(this.message);

  final String message;
}

typedef _Range = (num, num);
typedef _Spot = (double, double);

/// The figure to draw (null: none, or not drawable), and what was wrong.
(Json?, List<String>) checkFigure(
  Object? raw, {
  required void Function(String) warn,
}) {
  if (raw is! Json) return (null, []);
  final bad = <String>[];
  try {
    return (_build(raw, bad, warn), bad);
  } on _FigureError catch (error) {
    warn('figure rejected: ${error.message}');
    return (null, ['rejected: ${error.message}']);
  }
}

Json _build(Json raw, List<String> bad, void Function(String) warn) {
  final x = _range(raw['x'], 'x');
  final y = _range(raw['y'], 'y');
  final params = [
    for (final one in _each(raw['params'], _maxParams, 'sliders', bad))
      _param(one),
  ];
  final frame = _Frame(x, y, {
    for (final one in params)
      one['name']! as String: (one['value']! as num).toDouble(),
  });
  final items = <Json>[];
  final entries = _each(raw['items'], _maxItems, 'items', bad);
  for (final (at, entry) in entries.indexed) {
    try {
      final item = _item(entry, frame);
      if (frame.misses(_spots(item, frame))) {
        bad.add('item ${at + 1} (${item['kind']}) lies outside the window');
      }
      items.add(item);
    } on _FigureError catch (error) {
      warn('figure item ${at + 1} dropped: ${error.message}');
      bad.add('item ${at + 1} left out: ${error.message}');
    }
  }
  if (items.isEmpty) throw _FigureError(['no item to draw', ...bad].join('; '));
  return {
    'title': _words(raw['title'], _maxTitle),
    'x': [x.$1, x.$2],
    'y': [y.$1, y.$2],
    for (final flag in const ['axes', 'equal'])
      if (raw[flag] == true) flag: true,
    if (params.isNotEmpty) 'params': params,
    'items': items,
  };
}

/// The window and the first values of the sliders, at which each item is tried.
class _Frame {
  const new(this.x, this.y, this.env);

  final _Range x;
  final _Range y;
  final Env env;

  /// Whether the box around [spots] lies wholly outside the window.
  bool misses(List<_Spot> spots) =>
      _isOutside(spots.map((spot) => spot.$1), x) ||
      _isOutside(spots.map((spot) => spot.$2), y);

  static bool _isOutside(Iterable<double> along, _Range range) =>
      along.reduce(max) < range.$1 || along.reduce(min) > range.$2;
}

num _number(Object? raw, String what) {
  if (raw is! num) throw _FigureError('$what must be a number');
  if (!raw.isFinite) throw _FigureError('$what must be finite');
  return raw;
}

_Range _range(Object? raw, String what) {
  if (raw is! List<Object?> || raw.length != 2) {
    throw _FigureError('$what must be [min, max]');
  }
  final low = _number(raw[0], what);
  final high = _number(raw[1], what);
  if (low >= high) throw _FigureError('$what: min must be below max');
  return (low, high);
}

/// One line of plain text: a label is painted, so the `$$` of LaTeX goes.
String _words(Object? raw, int limit) => firstChars(
  splitWords(textOr(raw).replaceAll(r'\n', ' ').replaceAll(r'$', '')).join(' '),
  limit,
);

Json _param(Object? raw) {
  if (raw is! Json) throw const _FigureError('a slider must be an object');
  final name = textOr(raw['name']);
  if (!_name.hasMatch(name) ||
      _curves.containsValue(name) ||
      exprFunctions.contains(name)) {
    throw _FigureError(
      'slider name ${pythonReprOf(name)} is not usable '
      '(letters, not x, t or a function)',
    );
  }
  final (low, high) = _range([raw['min'], raw['max']], 'slider $name');
  final said = _number(
    raw.containsKey('value') ? raw['value'] : low,
    'slider $name',
  );
  final label = _words(raw['label'], _maxLabel);
  return {
    'name': name,
    'label': label.isEmpty ? name : label,
    'min': low,
    'max': high,
    'value': said < low
        ? low
        : said > high
        ? high
        : said,
  };
}

/// A coordinate or a curve: a number, or an expression of [names].
Expr _run(Object? raw, Set<String> names) {
  if (raw is String) {
    try {
      return parseExpr(raw, names);
    } on FormatException catch (error) {
      throw _FigureError(error.message);
    }
  }
  final value = _number(raw, 'a coordinate').toDouble();
  return (_) => value;
}

/// Points that the item covers at the first values of the sliders.
List<_Spot> _spots(Json item, _Frame frame) {
  double at(Object? raw) {
    final value = _run(raw, frame.env.keys.toSet())(frame.env);
    if (!value.isNaN) return value;
    throw _FigureError(
      "${reprOf(raw)} has no value at the sliders' first values",
    );
  }

  final kind = item['kind'];
  if (_curves[kind] case final over?) {
    return _curve(item, over, frame, at(item['from']), at(item['to']));
  }
  final spots = [
    for (final point in item['at']! as List<Object?>)
      if (point case [final x, final y]) (at(x), at(y)),
  ];
  if (kind == 'circle') {
    final (x, y) = spots.first;
    final r = at(item['r']);
    return [(x - r, y - r), (x + r, y + r)];
  }
  return [
    ...spots,
    if (kind == 'bar')
      for (final (x, _) in spots) (x, 0),
  ];
}

List<_Spot> _curve(
  Json item,
  String over,
  _Frame frame,
  double low,
  double high,
) {
  final names = {over, ...frame.env.keys};
  final run = _run(item['expr'], names);
  final other = _run(item['expr_y'] ?? 0, names);
  final spots = <_Spot>[];
  for (var step = 0; step <= _samples; step++) {
    // Off the round values, where 1/x and log(x) most often have no value.
    final value = low + (high - low) * (step + 0.5) / (_samples + 1);
    final env = {...frame.env, over: value};
    final first = run(env);
    final spot = over == 'x' ? (value, first) : (first, other(env));
    if (!spot.$1.isNaN && !spot.$2.isNaN) spots.add(spot);
  }
  if (spots.isNotEmpty) return spots;
  throw _FigureError(
    '${reprOf(item['expr'])} has no value between '
    '${pythonGeneral(low)} and ${pythonGeneral(high)}',
  );
}

List<Object?> _points(Object? raw, String kind) {
  final (low, high) = _kinds[kind]!;
  final points = raw is List<Object?> ? raw : const <Object?>[];
  if (points.length < low || points.length > high) {
    final many = low == high ? '$low' : '$low to $high';
    throw _FigureError(
      '`at` needs $many [x, y] point(s), got ${points.length}',
    );
  }
  if (points.any((point) => point is! List<Object?> || point.length != 2)) {
    throw const _FigureError('each point of `at` must be [x, y]');
  }
  return points;
}

/// The item as the app gets it: only the fields that its kind uses.
Json _item(Object? raw, _Frame frame) {
  final kind = raw is Json ? raw['kind'] : null;
  if (raw is! Json || kind is! String || !_kinds.containsKey(kind)) {
    throw _FigureError('unknown kind ${reprOf(kind)}');
  }
  final item = <String, Object?>{'kind': kind};
  if (_curves.containsKey(kind)) {
    final expr = textOr(raw['expr']);
    if (pythonStrip(expr).isEmpty) {
      throw const _FigureError('`expr` is missing');
    }
    item['expr'] = expr;
    if (kind == 'path') {
      final other = textOr(raw['expr_y']);
      item['expr_y'] = other.isEmpty ? '0' : other;
    }
    final (from, to) = kind == 'plot' ? frame.x : (0, 1);
    item['from'] = raw.containsKey('from') ? raw['from'] : from;
    item['to'] = raw.containsKey('to') ? raw['to'] : to;
  } else {
    item['at'] = _points(raw['at'], kind);
  }
  if (kind == 'circle') item['r'] = raw.containsKey('r') ? raw['r'] : 1;
  final label = _words(raw['label'], _maxLabel);
  if (label.isNotEmpty) {
    item['label'] = label;
  } else if (kind == 'text') {
    throw const _FigureError('a text needs a `label`');
  }
  if (_colors.contains(raw['color'])) item['color'] = raw['color'];
  for (final flag in const ['dashed', 'fill']) {
    if (raw[flag] == true) item[flag] = true;
  }
  return item;
}

List<Object?> _each(Object? raw, int limit, String what, List<String> bad) {
  final found = raw is List<Object?> ? raw : const <Object?>[];
  if (found.length <= limit) return found;
  bad.add('only the first $limit $what were kept');
  return found.sublist(0, limit);
}
