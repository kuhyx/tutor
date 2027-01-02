/// Phrases that the learner never reads, cut from every model turn by code.
library;

import 'package:python_compat/python_compat.dart';

// Any wording of an answer passes, so the model must not ask for "your own".
final RegExp _ownWords = pythonRegExp(
  r'(?P<pre>\s*,?\s*)\b(?P<lead>in|using|with)\s+(?:your|their)\s+own[\s-]+words\b'
  r',?(?P<gap>\s*)(?P<next>\w?)',
  ignoreCase: true,
);

/// [text] without "in your own words" and its "using" and "their" forms.
String scrubWording(String text) => text.replaceAllMapped(_ownWords, (match) {
  final found = match as RegExpMatch;
  final next = found.namedGroup('next')!;
  final first = found.namedGroup('lead')![0];
  return first == first.toUpperCase()
      // The start of a sentence stays one.
      ? found.namedGroup('pre')!.replaceAll(',', '') + next.toUpperCase()
      : found.namedGroup('gap')! + next;
});
