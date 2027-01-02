/// The examples of a problem statement.
library;

import 'package:code_runner/src/literal.dart';
import 'package:code_runner/src/model.dart';
import 'package:code_runner/src/split.dart';
import 'package:python_compat/python_compat.dart';

final _label = RegExp(r'^(Input|Output)\s*:\s*(.*)$');
final _pair = RegExp(r'^([A-Za-z_]\w*)\s*=\s*(.+)$', dotAll: true);
final _anyOrder = RegExp('any order|order of the output', caseSensitive: false);
final _deepOrder = RegExp(
  'order of the (?:triplets|quadruplets|subsets|groups|pairs|elements)',
  caseSensitive: false,
);

Map<String, Object?> _arguments(String text) {
  final found = <String, Object?>{};
  for (final part in splitTopLevel(text)) {
    final pair = _pair.firstMatch(part);
    if (pair == null) {
      final shown = pythonReprOf(headOfText(part, 40));
      throw FormatException('not a name = value pair: $shown');
    }
    found[pair[1]!] = readValue(pair[2]!);
  }
  return found;
}

/// The examples before the first `## ` heading of [statement].
///
/// One that cannot be read is told to [warn] and left out.
List<Example> parseExamples(
  String statement, {
  required void Function(String line) warn,
}) {
  final lines = pythonSplitLines(statement);
  final end = lines.indexWhere((line) => line.startsWith('## '));
  final body = end < 0 ? lines : lines.sublist(0, end);
  final text = body.join('\n');
  final order = _deepOrder.hasMatch(text)
      ? Order.deep
      : _anyOrder.hasMatch(text)
      ? Order.any
      : Order.exact;
  final found = <Example>[];
  String? pending;
  var number = 0;
  for (final line in body) {
    final label = _label.firstMatch(
      pythonStrip(line.replaceAll('**', '').replaceAll('`', '')),
    );
    if (label == null) continue;
    final said = pythonStrip(label[2]!);
    if (label[1] == 'Input') {
      pending = said;
      continue;
    }
    if (pending == null) continue;
    number++;
    try {
      final args = _arguments(pending);
      found.add(Example(number, args, readValue(said), order));
    } on FormatException catch (error) {
      warn('example $number skipped, not runnable: ${error.message}');
    }
    pending = null;
  }
  return found;
}
