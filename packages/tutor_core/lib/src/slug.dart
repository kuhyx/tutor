/// Ids and search words out of free text, as the server makes them.
library;

import 'package:tutor_core/src/casefold.dart';
import 'package:tutor_core/src/ids.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// The longest id.
const maxId = 48;

final _gap = RegExp('[^$slugChars]+');
final _word = RegExp('[$slugChars]+');

/// The words of [text] in lower case, the one way to match and to search.
///
/// The letters are composed first, so "pojęcia" stays one word.
List<String> tokenize(String text) => [
  for (final found in _word.allMatches(unorm.nfc(pythonLower(text)))) found[0]!,
];

/// A new id from [text]: words in lower case, cut at a word.
///
/// An id that is in [taken] gets `-2`, `-3` and so on. Text without one usable
/// letter gives [fallback].
String slugOf(
  String text, {
  Iterable<String> taken = const [],
  String fallback = 'item',
}) {
  final words = [
    for (final word in unorm.nfc(casefold(text)).split(_gap))
      if (word.isNotEmpty) word,
  ];
  var base = '';
  for (final word in words) {
    final longer = base.isEmpty ? word : '$base-$word';
    if (longer.length > maxId - 3) break;
    base = longer;
  }
  if (base.isEmpty) {
    base = words.isEmpty
        ? fallback
        // All letters of an id are one UTF-16 unit long.
        : words.first.substring(0, maxId - 3);
  }
  final used = taken.toSet();
  var candidate = base;
  for (var n = 2; used.contains(candidate); n++) {
    candidate = '$base-$n';
  }
  return candidate;
}
