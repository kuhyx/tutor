/// The small math language of a figure's curves and moving points: numbers,
/// names, `+ - * / ^` and GLSL's functions. The text is the model's, so it is
/// parsed here and never run as code. The server has the same parser
/// (`tutor/figure_expr.py`); `contract/figure_expr_vectors.json` holds both.
library;

import 'dart:math' as math;

/// The values of the names an expression may use.
typedef Env = Map<String, double>;

/// A parsed expression; NaN where it has no real value.
typedef Expr = double Function(Env env);

/// The longest expression taken.
const kExprMaxChars = 200;

const _maxDepth = 40;
const Map<String, double> _constants = {
  'pi': math.pi,
  'tau': 2 * math.pi,
  'e': math.e,
};
final RegExp _token = RegExp(
  r'\s*(?:(\d+\.?\d*(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?)'
  r'|([A-Za-z_]\w*)|(\*\*|[-+*/^(),]))',
);

double _clamp(double x, double low, double high) =>
    math.min(math.max(x, low), high);

double _floor(double x) => x.isFinite ? x.floorToDouble() : double.nan;

double _smoothstep(double low, double high, double x) {
  final t = _clamp((x - low) / (high - low), 0, 1);
  return t * t * (3 - 2 * t);
}

double _pow(double a, double b) => math.pow(a, b).toDouble();

typedef _Run = double Function(List<double> v);

final Map<String, (int, _Run)> _functions = {
  'sin': (1, (v) => math.sin(v[0])),
  'cos': (1, (v) => math.cos(v[0])),
  'tan': (1, (v) => math.tan(v[0])),
  'asin': (1, (v) => math.asin(v[0])),
  'acos': (1, (v) => math.acos(v[0])),
  'atan': (1, (v) => math.atan(v[0])),
  'atan2': (2, (v) => math.atan2(v[0], v[1])),
  'sqrt': (1, (v) => math.sqrt(v[0])),
  'abs': (1, (v) => v[0].abs()),
  'exp': (1, (v) => math.exp(v[0])),
  'log': (1, (v) => math.log(v[0])),
  'log2': (1, (v) => math.log(v[0]) / math.ln2),
  'floor': (1, (v) => _floor(v[0])),
  'ceil': (1, (v) => -_floor(-v[0])),
  'fract': (1, (v) => v[0] - _floor(v[0])),
  'sign': (1, (v) => v[0].sign),
  'pow': (2, (v) => _pow(v[0], v[1])),
  'min': (2, (v) => math.min(v[0], v[1])),
  'max': (2, (v) => math.max(v[0], v[1])),
  'mod': (2, (v) => v[0] - v[1] * _floor(v[0] / v[1])),
  'step': (2, (v) => v[1] >= v[0] ? 1 : 0),
  'clamp': (3, (v) => _clamp(v[0], v[1], v[2])),
  'mix': (3, (v) => v[0] * (1 - v[2]) + v[1] * v[2]),
  'smoothstep': (3, (v) => _smoothstep(v[0], v[1], v[2])),
};

/// Parses [text] over [names]. Throws a [FormatException] when it is not an
/// expression.
Expr parseExpr(String text, Set<String> names) {
  if (text.length > kExprMaxChars) {
    throw FormatException('longer than $kExprMaxChars characters', text);
  }
  final parser = _Parser(text, names);
  final run = parser.total();
  if (parser.left.isNotEmpty) throw parser.fail('unexpected text');
  return (env) {
    final value = run(env);
    return value.isFinite ? value : double.nan;
  };
}

// Recursive descent: sum > product > sign > power > atom.
class _Parser {
  new(this.text, this.names) {
    final end = text.trimRight().length;
    var at = 0;
    while (at < end) {
      final match = _token.matchAsPrefix(text, at);
      if (match == null) throw fail('unexpected character');
      left.add(match[0]!.trim().replaceAll('**', '^'));
      at = match.end;
    }
  }

  final String text;
  final Set<String> names;
  final List<String> left = [];
  int _depth = 0;

  FormatException fail(String why) => FormatException(why, text);

  bool _nextIs(Set<String> wanted) =>
      left.isNotEmpty && wanted.contains(left.first);

  void _take(String wanted) {
    if (!_nextIs({wanted})) throw fail('missing $wanted');
    left.removeAt(0);
  }

  Expr total() {
    if (++_depth > _maxDepth) throw fail('too deeply nested');
    var out = _product();
    while (_nextIs(const {'+', '-'})) {
      final (a, plus, b) = (out, left.removeAt(0) == '+', _product());
      out = plus ? (env) => a(env) + b(env) : (env) => a(env) - b(env);
    }
    _depth--;
    return out;
  }

  Expr _product() {
    var out = _signed();
    while (_nextIs(const {'*', '/'})) {
      final (a, times, b) = (out, left.removeAt(0) == '*', _signed());
      out = times ? (env) => a(env) * b(env) : (env) => a(env) / b(env);
    }
    return out;
  }

  Expr _signed() {
    var flip = false;
    while (_nextIs(const {'+', '-'})) {
      if (left.removeAt(0) == '-') flip = !flip;
    }
    var base = _atom();
    // Binds tighter than the sign: -x^2 is -(x^2).
    if (_nextIs(const {'^'})) {
      left.removeAt(0);
      final (a, b) = (base, _signed());
      base = (env) => _pow(a(env), b(env));
    }
    final whole = base;
    return flip ? (env) => -whole(env) : whole;
  }

  Expr _atom() {
    if (left.isEmpty) throw fail('something is missing at the end');
    final token = left.removeAt(0);
    if (token == '(') {
      final inside = total();
      _take(')');
      return inside;
    }
    if (RegExp(r'^[\d.]').hasMatch(token)) {
      final value = double.parse(token);
      return (_) => value;
    }
    if (_functions[token] case (final count, final run)?) {
      return _call(count, run);
    }
    if (names.contains(token)) return (env) => env[token] ?? double.nan;
    if (_constants[token] case final value?) return (_) => value;
    throw fail('unknown $token');
  }

  Expr _call(int count, _Run run) {
    _take('(');
    final args = [total()];
    while (_nextIs(const {','})) {
      left.removeAt(0);
      args.add(total());
    }
    _take(')');
    if (args.length != count) throw fail('takes $count value(s)');
    return (env) => run([for (final arg in args) arg(env)]);
  }
}
