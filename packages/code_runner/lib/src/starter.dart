/// The starter code of a problem: which function the solution must have.
library;

import 'package:code_runner/src/model.dart';
import 'package:code_runner/src/split.dart';

const _ident = r'[A-Za-z_$][\w$]*';
final _blockComment = RegExp(r'/\*.*?\*/', dotAll: true);
final _lineComment = RegExp(r'^\s*(?://|#).*$', multiLine: true);
final _pyClass = RegExp(r'^class\s+(\w+)', multiLine: true);
final _pyDef = RegExp(r'\bdef\s+(?!__)(\w+)\s*\(');
final _pyFunction = RegExp(r'^def\s+(\w+)\s*\(', multiLine: true);
final _jsClass = RegExp('^\\s*class\\s+($_ident)', multiLine: true);
final _jsMethod = RegExp(
  '^\\s+(?:async\\s+)?(?!constructor\\b)($_ident)\\s*\\(',
  multiLine: true,
);
final _jsAssigned = RegExp(
  '\\b(?:var|let|const)\\s+($_ident)\\s*(?::[^=]+)?=\\s*'
  r'(?:async\s+)?(?:function\b\s*\w*\s*)?\(',
);
final _jsDeclared = RegExp('\\bfunction\\s+($_ident)\\s*\\(');
final _name = RegExp(_ident);
const _notMethods = {
  'if', 'for', 'while', 'switch', 'catch', 'return', 'function', //
};

/// The function that is called, in a class or alone.
typedef Entry = ({String? cls, String name, List<String> params});

/// From [open] to the bracket that closes it.
String _balanced(String text, int open) {
  var depth = 0;
  for (var at = open; at < text.length; at++) {
    final sign = text[at];
    if ('([{'.contains(sign) || (sign == '<' && depth > 0)) {
      depth++;
    } else if (')]}'.contains(sign) ||
        (sign == '>' && text[at - 1] != '=' && depth > 1)) {
      depth--;
      if (depth == 0) return text.substring(open + 1, at);
    }
  }
  return text.substring(open + 1);
}

List<String> _params(String code, int open) => [
  for (final part in splitTopLevel(_balanced(code, open)))
    ?_name.matchAsPrefix(part)?[0],
];

Entry _entry(String code, String? owner, RegExpMatch found) => (
  cls: owner,
  name: found[1]!,
  params: [
    for (final name in _params(code, found.end - 1))
      if (owner == null || name != 'self') name,
  ],
);

Entry? _python(String text) {
  final code = text.replaceAll(_lineComment, '');
  final owner = _pyClass.firstMatch(code);
  final found = owner == null
      ? _pyFunction.firstMatch(code)
      : _pyDef.allMatches(code, owner.end).firstOrNull;
  return found == null ? null : _entry(code, owner?[1], found);
}

Entry? _javascript(String text) {
  final code = text.replaceAll(_blockComment, '').replaceAll(_lineComment, '');
  final owner = _jsClass.firstMatch(code);
  final found = owner == null
      ? _jsAssigned.firstMatch(code) ?? _jsDeclared.firstMatch(code)
      : _jsMethod
            .allMatches(code, owner.end)
            .where((method) => !_notMethods.contains(method[1]))
            .firstOrNull;
  return found == null ? null : _entry(code, owner?[1], found);
}

/// The entry point in the starter code [text]; throws a [RunnerError].
Entry parseStarter(String language, String text) =>
    (language == 'python3' ? _python(text) : _javascript(text)) ??
    (throw RunnerError('no entry point found in the $language starter code'));

final _lines = RegExp(r'[^\n]*\n|[^\n]+$');

/// The code under "## Starter code" in [statement], or nothing.
String extractStarter(String statement) {
  final lines = [for (final line in _lines.allMatches(statement)) line[0]!];
  final head = lines.indexWhere((line) => line.startsWith('## Starter code'));
  if (head < 0) return '';
  final body = lines.skip(head + 1);
  final fenced = body.firstOrNull?.startsWith('```') ?? false;
  final end = fenced ? '```' : '## ';
  return body
      .skip(fenced ? 1 : 0)
      .takeWhile((line) => !line.startsWith(end))
      .join();
}
