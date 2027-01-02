/// What the coach asks of his messages (`DOCS-contract-coach.md`, "Gates").
library;

import 'package:python_compat/python_compat.dart';

/// How many turns a problem gets by its difficulty.
const turnBudget = {'easy': 16, 'medium': 24, 'hard': 32};

/// How often a list or an explanation may miss something.
const mostTries = 3;
const _confusedStop = 2;

/// What he may choose when the talk goes in circles.
const wayOut = ['write it', 'hint!', 'reveal'];

/// How a list begins, by the kind of the problem.
const gateLabel = {'algo': 'req', 'sql': 'shape'};

final RegExp _label = pythonRegExp(r'^\s*(req|shape)\s*:', ignoreCase: true);
final RegExp _fence = pythonRegExp('```.*?```', dotAll: true);
final RegExp _sqlStatement = pythonRegExp(
  r'\bselect\b.+?\bfrom\b|\b(?:insert\s+into|delete\s+from)\b'
  r'|\bupdate\s+\w+\s+set\b|\bwith\s+\w+\s+as\s*\(',
  ignoreCase: true,
  dotAll: true,
);
final RegExp _program = pythonRegExp(
  r'=>|^\s*(?:function\b|def\s+\w+\s*\(|class\s+\w+|(?:const|let|var)\s+\w+\s*='
  r'|(?:for|while|if)\s*\(|import\s+\w)|[;{]\s*$|^\s*\}',
  multiLine: true,
);
final RegExp _circles = pythonRegExp(
  r'going in circles|^\W*stop\W*$',
  ignoreCase: true,
);
final RegExp _confused = pythonRegExp(
  r'i\s+don.?t\s+understand|nie rozumiem',
  ignoreCase: true,
);
final RegExp _row = pythonRegExp(r'^\s*\|(.+)\|\s*$');
final RegExp _output = pythonRegExp(r'Output\s*:?\**');
final RegExp _sign = RegExp(r'[\p{L}\p{N}]', unicode: true);
final RegExp _sentenceEnd = pythonRegExp(r'(?<=[.?!])\s+');

/// The cells of a table row in [line], as they stand; null for no row.
List<String>? cellsIn(String line) =>
    _row.matchAsPrefix(line)?[1]!.split('|').map(pythonStrip).toList();

/// The sentences of [text]; the last may be empty.
List<String> sentencesOf(String text) => text.split(_sentenceEnd);

/// How many sentences [text] has.
int countSentences(String text) =>
    sentencesOf(pythonStrip(text)).where((one) => one.isNotEmpty).length;

/// `req` or `shape` when [text] opens with that label.
String? labelOf(String text) => _label.matchAsPrefix(text)?[1]!.toLowerCase();

/// Whether [text] is code: a fence, or a clear statement for this [kind].
bool isCode(String text, String kind) =>
    _fence.hasMatch(text) ||
    (kind == 'sql' ? _sqlStatement : _program).hasMatch(text);

/// The header of the first table after `Output:` in [statement].
List<String> outputColumns(String statement) {
  final found = _output.firstMatch(statement);
  if (found == null) return const [];
  for (final line in pythonSplitLines(statement.substring(found.end))) {
    // "..." stands for the columns that the example leaves out.
    if (cellsIn(line) case final cells?) {
      return [...cells.where(_sign.hasMatch)];
    }
  }
  return const [];
}

/// Whether [text] names every output column of [statement], and those that it
/// does not.
(String, List<String>) shapeVerdict(String statement, String text) {
  final columns = outputColumns(statement);
  if (columns.isEmpty) return ('unverified', const []);
  final said = text.toLowerCase();
  final missing = [
    for (final column in columns)
      if (!said.contains(column.toLowerCase())) column,
  ];
  return (missing.isEmpty ? 'pass' : 'incomplete', missing);
}

/// Whether to stop and offer the [wayOut], and how often in a row he now said
/// that he does not understand, after [confused] times.
(bool, int) frustration(String text, int confused) {
  if (_circles.hasMatch(text)) return (true, 0);
  if (!_confused.hasMatch(text)) return (false, 0);
  return (confused + 1 >= _confusedStop, (confused + 1) % _confusedStop);
}
