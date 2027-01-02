/// Whether an answer is right: numbers with a tolerance, and the order rules.
library;

import 'dart:math';

import 'package:code_runner/src/model.dart';
import 'package:python_compat/python_compat.dart';

const _tolerance = 1e-5; // LeetCode takes what is that near.

/// An answer with more levels than this is not one: it is made to break us.
const int maxDepth = 64;

/// Whether [value] has lists or objects more than [maxDepth] deep.
bool isTooDeep(Object? value) {
  final stack = [(value, 0)];
  while (stack.isNotEmpty) {
    final (node, depth) = stack.removeLast();
    final inside = switch (node) {
      final List<Object?> items => items,
      final Map<String, Object?> fields => fields.values,
      _ => null,
    };
    if (inside == null) continue;
    if (depth >= maxDepth) return true;
    for (final child in inside) {
      stack.add((child, depth + 1));
    }
  }
  return false;
}

double? _number(Object? value) => switch (value) {
  final num number => number.toDouble(),
  final BigInt number => number.toDouble(),
  _ => null,
};

bool _near(double one, double other) {
  if (one == other) return true;
  if (!one.isFinite || !other.isFinite) return false;
  final scale = max(one.abs(), other.abs());
  return (one - other).abs() <= max(_tolerance * scale, _tolerance);
}

bool _same(Object? expected, Object? actual) {
  if ((_number(expected), _number(actual)) case (final one?, final other?)) {
    return _near(one, other);
  }
  return switch ((expected, actual)) {
    (final List<Object?> one, final List<Object?> other) =>
      one.length == other.length &&
          one.indexed.every((item) => _same(item.$2, other[item.$1])),
    (final Map<String, Object?> one, final Map<String, Object?> other) =>
      one.length == other.length &&
          one.entries.every(
            (item) =>
                other.containsKey(item.key) &&
                _same(item.value, other[item.key]),
          ),
    _ => expected == actual,
  };
}

Object? _sorted(Object? value, {required bool deep}) {
  if (value is! List<Object?>) return value;
  final keyed = [
    for (final item in value)
      if (deep ? _sorted(item, deep: true) : item case final ready)
        (pythonJsonEncode(ready, sortKeys: true, ascii: false), ready),
  ]..sort((one, other) => compareByCodePoint(one.$1, other.$1));
  return [for (final (_, item) in keyed) item];
}

/// Whether [actual] is a right answer where [expected] is the answer.
///
/// Neither may be [isTooDeep].
bool matches(Object? expected, Object? actual, Order order) {
  if (order == Order.exact) return _same(expected, actual);
  final deep = order == Order.deep;
  return _same(_sorted(expected, deep: deep), _sorted(actual, deep: deep));
}
