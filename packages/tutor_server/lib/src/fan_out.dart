/// Many model calls side by side.
library;

import 'dart:async';
import 'dart:math';

/// So many at once: the cards of one module.
const fanOutWidth = 12;

/// What [ask] gives for each of [items], in their order.
///
/// All calls end before the first failure is thrown, so none is left running.
Future<List<R>> fanOut<T, R>(
  List<T> items,
  Future<R> Function(T item) ask,
) async {
  final found = List<R?>.filled(items.length, null);
  final failed = <int, (Object, StackTrace)>{};
  var next = 0;
  Future<void> work() async {
    while (next < items.length) {
      final at = next++;
      try {
        found[at] = await ask(items[at]);
      } on Object catch (error, trace) {
        failed[at] = (error, trace);
      }
    }
  }

  await [for (var one = 0; one < min(fanOutWidth, items.length); one++) work()]
      .wait;
  if (failed.isNotEmpty) {
    final (error, trace) = failed[failed.keys.reduce(min)]!;
    Error.throwWithStackTrace(error, trace);
  }
  return [for (final one in found) one as R];
}
