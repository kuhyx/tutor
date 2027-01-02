/// Picks the sentence of a page that supports the answer of a card.
///
/// The model has no tools when it proposes a card, so a quote of its own would
/// be from memory. The one picked here still goes through the excerpt check.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/sources.dart';

const _minWords = 6;
const _maxWords = 40;

// An excerpt shares this many of the answer's words, and a third of them.
const _minShared = 3;

// "storage limitation" cannot share three words; it needs all of its own.
const _minHint = 2;

final RegExp _sentence = pythonRegExp(r'(?<=[.!?])\s+');
final RegExp _footnote = pythonRegExp(
  r'\[\s*(?:\d+|[a-z]|citation needed|note \d+)\s*\]',
);
final _word = RegExp('[a-z0-9]+');
const _stop = {
  'the', 'and', 'for', 'are', 'but', 'not', 'you', 'all', 'any', 'can', //
  'had', 'her', 'was', 'one', 'our', 'out', 'has', 'its', 'with', 'that', //
  'this', 'from', 'they', 'will', 'would', 'there', 'their', 'what', 'when', //
  'which', 'into', 'than', 'then', 'them', 'these', 'those', 'been', 'have', //
  'were', 'does', 'also', 'such',
};

/// The words of three or more letters that carry meaning, in lower case.
Set<String> contentWords(String text) => {
  for (final found in _word.allMatches(normaliseSource(text)))
    if (found[0]! case final word
        when word.length >= 3 && !_stop.contains(word))
      word,
};

/// The sentence, or parts of 40 words, 10 apart, when it is longer.
Iterable<String> _windows(String sentence) {
  final words = splitWords(sentence);
  if (words.length <= _maxWords) {
    return [if (words.length >= _minWords) sentence];
  }
  final last = words.length - _maxWords;
  return [
    for (var at = 0; at < last; at += 10) at,
    last,
  ].map((at) => words.sublist(at, at + _maxWords).join(' '));
}

/// The excerpt of [text] that supports the answer [back] best, or null.
///
/// The words of [hint], in the language of the page, replace those of the
/// answer: a card in another language shares no word with its page.
String? supportingQuote(
  String text,
  String back, {
  String front = '',
  String hint = '',
}) {
  final hinted = contentWords(hint);
  final answer = hinted.isEmpty ? contentWords(back) : hinted;
  final question = contentWords('$front $back');
  var need = max(_minShared, (answer.length / 3).ceil());
  if (hinted.isNotEmpty) need = max(_minHint, min(need, answer.length));
  var best = (0, 0);
  String? chosen;
  final flat = splitWords(text.replaceAll(_footnote, '')).join(' ');
  for (final window in flat.split(_sentence).expand(_windows)) {
    final words = contentWords(window);
    final score = (
      words.intersection(answer).length,
      words.intersection(question).length,
    );
    final isBetter =
        score.$1 > best.$1 || (score.$1 == best.$1 && score.$2 > best.$2);
    if (score.$1 >= need && isBetter) (best, chosen) = (score, window);
  }
  return chosen;
}
