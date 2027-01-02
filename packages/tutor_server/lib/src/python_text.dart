/// Small things that Python does to text, which the prompts depend on.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' show casefold;

final _space = RegExp('[$pythonSpaceClass]+');

/// `text.split()`.
List<String> splitWords(String text) => [
  for (final word in text.split(_space))
    if (word.isNotEmpty) word,
];

/// `text[:most]`: Python counts whole characters, not halves of an emoji.
String firstChars(String text, int most) =>
    text.length <= most ? text : String.fromCharCodes(text.runes.take(most));

/// `text[-most:]`.
String lastChars(String text, int most) => text.length <= most
    ? text
    : String.fromCharCodes(text.runes.skip(max(0, lengthOf(text) - most)));

/// `len(text)`.
int lengthOf(String text) => text.runes.length;

/// [text] with its case and its gaps made plain, to compare it.
String plainOf(String text) => casefold(splitWords(text).join(' '));

/// `repr(value)` of a JSON value.
String reprOf(Object? value) =>
    value is String ? pythonReprOf(value) : pythonStrOf(value);

/// `str(value or "")`.
String textOr(Object? value) => pythonTruthOf(value) ? pythonStrOf(value) : '';
