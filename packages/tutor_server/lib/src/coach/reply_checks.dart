/// What a reply of the coach may be; no model is asked.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/coach/gates.dart';
import 'package:tutor_server/src/python_text.dart';

const _highest = 3;
final RegExp _fence = pythonRegExp('```.*?```', dotAll: true);
final RegExp _span = pythonRegExp(r'```.*?```|`[^`\n]+`', dotAll: true);
// A line of code outside a span begins with a keyword in this very case, so
// "If" or "For" of a sentence never counts. The local model uses no fences.
final RegExp _codeLine = pythonRegExp(
  '^[ \\t]*(?:${const [
    'def', 'class', 'return', 'for', 'while', 'elif', 'lambda', 'import', //
    'function', 'const', 'let', 'var', 'public', 'int', 'void', //
    'SELECT', 'WITH', 'INSERT', 'UPDATE', 'DELETE', //
  ].join('|')})\\b.*\$',
  multiLine: true,
);
final RegExp _sqlWord = pythonRegExp(
  r'\b(?:select|from|where|group\s+by|join|case|when|having|union)\b',
  ignoreCase: true,
);
final RegExp _codeSign = pythonRegExp(r'[(=]|\.\.\.');
final RegExp _refers = pythonRegExp(
  r'\b(?:your\s+(?:query|code|solution|snippet|attempt|function|answer)'
  r'|the\s+(?:table|output|result|rows))\b',
  ignoreCase: true,
);
final RegExp _rung = RegExp(r'^H[0-3]$');
final RegExp _order = pythonRegExp(
  '(try|write|predict|explain|tell|describe|trace|run|paste|list|sketch|walk|'
  'show|give|say|name|work|think|check|change|fix|look|answer|type|fill|pick|'
  r'do)\b',
  ignoreCase: true,
);
final RegExp _signature = pythonRegExp(
  r'(?:function\s*(\w*)|def\s+(\w+)|(\w+)\s*=\s*(?:function)?)\s*\(([^)]*)\)',
);
final RegExp _quoted = pythonRegExp('"[^"]*"|“[^”]*”');
final RegExp _paragraph = pythonRegExp(r'\n\s*\n');
final RegExp _marks = RegExp('[*_>`()]');
final RegExp _tableName = pythonRegExp(r'Table:\s*(\w+)');
final RegExp _comment = pythonRegExp(r'/\*.*?\*/|//[^\n]*', dotAll: true);
final RegExp _word = pythonRegExp(r'\w+', full: true);
final RegExp _gap = pythonRegExp(r'\s+');
final RegExp _question = pythonRegExp(r'[^.?!\n]*\?');
final RegExp _leadIn = pythonRegExp(r'[^\n]*:[ \t]*\n*\Z');
final RegExp _ticks = RegExp(r'^`+|`+$');

/// Why [reply] is not one question or one instruction; null for nothing.
String? questionProblem(String reply) {
  final prose = reply.replaceAll(_fence, '\n\n').replaceAll(_quoted, 'it');
  final paragraphs = [
    for (final one in prose.split(_paragraph))
      if (pythonStrip(one) case final text when text.isNotEmpty) text,
  ];
  if (paragraphs.isEmpty || '?'.allMatches(prose).length > 1) {
    return 'it asks more than one question; ask exactly one';
  }
  final last = pythonStrip(paragraphs.last.replaceAll(_marks, ''));
  final end = pythonStrip(
    sentencesOf(last).lastWhere((one) => one.isNotEmpty, orElse: () => ''),
  );
  return end.endsWith('?') || _order.matchAsPrefix(end) != null
      ? null
      : 'it must end on one question or one instruction';
}

/// The names that his code would use: those of the [starter], or of the tables
/// and columns of [statement].
Set<String> namesIn(String starter, String statement, String kind) {
  final names = <String>{
    if (kind == 'sql')
      for (final line in pythonSplitLines(statement)) ...[
        ...?cellsIn(line),
        for (final found in _tableName.allMatches(line)) found[1]!,
      ],
  };
  for (final found in _signature.allMatches(starter.replaceAll(_comment, ''))) {
    names
      ..addAll([found[1], found[2], found[3]].nonNulls)
      ..addAll([
        for (final given in found[4]!.split(','))
          pythonStrip(pythonStrip(given).split(':').first.split('=').first)
              .replaceFirst(RegExp(r'^\*+'), ''),
      ]);
  }
  return {
    for (final name in names)
      if (lengthOf(name) > 1 && _word.hasMatch(name)) name,
  };
}

String _squash(String text) => pythonStrip(text.replaceAll(_gap, ' '));

/// The first piece of [reply] that he could paste, and its code.
(String, String)? _pasteable(
  String reply,
  Set<String> names,
  String allowed,
  String kind,
) {
  final seen = _squash(allowed);
  final uses = [for (final name in names) pythonRegExp('\\b$name\\b')];
  for (final found in [
    ..._span.allMatches(reply),
    ..._codeLine.allMatches(reply.replaceAll(_span, '')),
  ]) {
    final piece = found[0]!;
    var body = pythonStrip(piece.replaceAll(_ticks, ''));
    final line = body.indexOf('\n');
    if (line >= 0) body = body.substring(line + 1);
    if ((kind == 'sql' ? _sqlWord : _codeSign).hasMatch(body) &&
        uses.any((use) => use.hasMatch(body)) &&
        !seen.contains(_squash(body))) {
      return (piece, body);
    }
  }
  return null;
}

/// Why [reply] gives code away: it uses the [names] of the problem and is no
/// quote of what is [allowed]; null for nothing.
String? codeProblem(
  String reply,
  Set<String> names,
  String allowed,
  String kind,
) => switch (_pasteable(reply, names, allowed, kind)) {
  null => null,
  (_, final body) =>
    'it writes code kuhy could paste (${firstChars(_squash(body), 60)}); '
        'describe instead',
};

/// [reply] without its questions, but for the last one.
String lastQuestionOnly(String reply) {
  final asked = [..._question.allMatches(reply)];
  var left = reply;
  for (final found in asked.reversed.skip(1)) {
    left = left.replaceRange(found.start, found.end, '');
  }
  return left.replaceAll(RegExp(r'[ \t]{2,}'), ' ');
}

/// [reply] without the pieces that [codeProblem] refuses.
String withoutCode(
  String reply,
  Set<String> names,
  String allowed,
  String kind,
) {
  var left = reply;
  while (true) {
    final piece = _pasteable(left, names, allowed, kind)?.$1;
    final at = piece == null ? -1 : left.indexOf(piece);
    if (at < 0) break;
    // The line that led to it ("The starter is:") goes too.
    final head = left.substring(0, at).replaceFirst(_leadIn, '');
    left = head + left.substring(at + piece!.length);
  }
  return pythonStrip(left.replaceAll(RegExp(r'\n{3,}'), '\n\n'));
}

/// `H0` to `H3` as 0 to 3, and -1 for none.
int rankOf(String rung) => rung.isEmpty ? -1 : int.parse(rung.substring(1));

/// The highest rung of a reply, where [hint] is how far he asked to climb.
int highestRung(int current, {required int hint, required bool hasFailed}) {
  if (hint > 0) return current < 0 ? 1 : min(current + hint, _highest);
  return hasFailed ? current + 1 : current;
}

/// Why [rung] is not allowed below [ceiling]; null for nothing.
String? rungProblem(String rung, int ceiling) {
  if (rung.isNotEmpty && !_rung.hasMatch(rung)) {
    return 'its rung must be H0, H1, H2, H3 or empty';
  }
  final wanted = rankOf(rung);
  return wanted > ceiling
      ? 'its rung H$wanted climbs too fast; the ceiling is H${max(ceiling, 0)}'
      : null;
}

/// [reply] with his last code and result, if it speaks of them without them.
String withShown(String reply, String code, String table) {
  if (!_refers.hasMatch(reply)) return reply;
  final shown = pythonStrip(code);
  return [
    reply,
    if (code.isNotEmpty && !reply.contains(shown))
      'Your last attempt:\n```\n$shown\n```',
    if (table.isNotEmpty && !reply.contains(table)) 'Last result:\n$table',
  ].join('\n\n');
}
