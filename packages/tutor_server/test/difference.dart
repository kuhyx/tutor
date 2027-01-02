/// The first place where two JSON values differ: a whole prompt is too long to
/// read in a failure.
library;

import 'dart:math';

const _around = 90;

String _short(Object? value) {
  final text = '$value';
  return text.length > 400 ? '${text.substring(0, 400)}…' : text;
}

/// Where and how [mine] is not [theirs]; null when they are equal.
String? differenceOf(Object? mine, Object? theirs, [String path = '']) {
  switch ((mine, theirs)) {
    case (final Map<Object?, Object?> a, final Map<Object?, Object?> b):
      for (final key in {...a.keys, ...b.keys}) {
        if (!a.containsKey(key)) {
          return '$path/$key only theirs: ${_short(b[key])}';
        }
        if (!b.containsKey(key)) {
          return '$path/$key only mine: ${_short(a[key])}';
        }
        final found = differenceOf(a[key], b[key], '$path/$key');
        if (found != null) return found;
      }
      return null;
    case (final List<Object?> a, final List<Object?> b):
      for (var at = 0; at < min(a.length, b.length); at++) {
        final found = differenceOf(a[at], b[at], '$path/$at');
        if (found != null) return found;
      }
      return a.length == b.length
          ? null
          : '$path has ${a.length} items, theirs ${b.length}: '
                '${_short([...a.skip(b.length), ...b.skip(a.length)])}';
    case (final String a, final String b) when a != b:
      var at = 0;
      while (at < min(a.length, b.length) && a[at] == b[at]) {
        at++;
      }
      String near(String text) =>
          text.substring(max(0, at - _around), min(text.length, at + _around));
      return '$path at $at\n  mine:   …${near(a)}…\n  theirs: …${near(b)}…';
    default:
      return mine == theirs
          ? null
          : '$path\n  mine:   ${_short(mine)}\n  theirs: ${_short(theirs)}';
  }
}
