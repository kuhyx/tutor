/// One thing for each question box: an entry with two questions becomes two.
///
/// Text before the first question stays with it, a task after the last one
/// stays with that; the parts get no choices, which were written for the whole.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;

// A question mark that ends a sentence: a space follows it.
final _end = RegExp('\\?[$pythonSpaceClass]+');

/// [text] as one question for each part; only [text] when it asks one thing.
List<String> splitAsk(String text) {
  final said = pythonStrip(text);
  final cuts = <int>[];
  var at = 0;
  for (final (text: chunk, :isCode) in codePieces(said)) {
    if (!isCode) {
      cuts.addAll([for (final found in _end.allMatches(chunk)) at + found.end]);
    }
    at += chunk.length;
  }
  // A task at the end stays with the last question.
  if (cuts.isNotEmpty && !said.endsWith('?')) cuts.removeLast();
  if (cuts.isEmpty) return [text];
  final bounds = [0, ...cuts, said.length];
  return [
    for (var part = 0; part + 1 < bounds.length; part++)
      pythonStrip(said.substring(bounds[part], bounds[part + 1])),
  ];
}

/// The questions one for each entry, and the raw choices still beside them.
(List<String>, List<Object?>) splitAsks(List<String> questions, Object? raw) {
  final listed = raw is List<Object?> ? raw : const <Object?>[];
  final said = <String>[];
  final choices = <Object?>[];
  for (final (at, question) in questions.indexed) {
    final parts = splitAsk(question);
    said.addAll(parts);
    choices.addAll(
      parts.length == 1
          ? [listed.elementAtOrNull(at)]
          : List<Object?>.filled(parts.length, null),
    );
  }
  return (said, choices);
}
