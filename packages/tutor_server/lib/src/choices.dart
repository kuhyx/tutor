/// The answers to tap under a question: none, or exactly three.
///
/// What the model offers is repaired, never trusted: anything that is not three
/// different short texts becomes none, and the list is made to line up with the
/// questions. The check of a turn is typed, so it never has any.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

const _perQuestion = 3;

/// The prompt asks for 12 at most; past this it is nothing to tap.
const _maxWords = 20;

/// The choices of one question; empty when they are not three short texts.
List<String> choicesOf(Object? raw) {
  if (raw is! List<Object?> || raw.length != _perQuestion) return const [];
  final kept = [for (final item in raw.whereType<String>()) pythonStrip(item)];
  final isGood =
      kept.length == _perQuestion &&
      kept.every((one) => one.isNotEmpty) &&
      kept.map(casefold).toSet().length == _perQuestion &&
      kept.every((one) => splitWords(one).length <= _maxWords);
  return isGood ? kept : const [];
}

/// The check of the model without choices: it is the one typed question.
Json? repairCheck(Object? raw) {
  if (raw is! Json) return null;
  return {
    ...raw,
    if (raw['question'] case final String question)
      'question': scrubWording(unescapeNewlines(question)),
    'choices': const <Object?>[],
  };
}

Object? _at(Object? raw, int at) =>
    raw is List<Object?> ? raw.elementAtOrNull(at) : null;

/// The questions of a turn and their choices, in a [random] order: the model
/// tends to write the right one first. An empty question goes with its choices.
(List<String>, List<List<String>>) pairChoices(
  List<String> questions,
  Object? raw,
  Random random,
) {
  final said = <String>[];
  final choices = <List<String>>[];
  for (final (at, question) in questions.indexed) {
    final text = pythonStrip(question);
    if (text.isEmpty) continue;
    said.add(text);
    choices.add([...choicesOf(_at(raw, at))]..shuffle(random));
  }
  return (said, choices);
}

/// One entry for each of so [many] questions; an old turn has none at all.
List<List<String>> alignChoices(int many, Object? raw) => [
  for (var at = 0; at < many; at++) choicesOf(_at(raw, at)),
];

/// The question boxes of the page and their choices, without a copy of [check].
(List<String>, List<List<String>>) questionBoxes(
  List<String> questions,
  Object? raw,
  Object? check,
) {
  final choices = alignChoices(questions.length, raw);
  final kept = [
    for (final (at, question) in questions.indexed)
      if (question != check) (question, choices[at]),
  ];
  return ([for (final one in kept) one.$1], [for (final one in kept) one.$2]);
}
