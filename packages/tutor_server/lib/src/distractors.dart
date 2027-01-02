/// The wrong options of the drill: the other cards that are closest to the
/// right one.
///
/// A topic alone is too wide: its other cards may be so far off that the answer
/// is plain. So the cards with the most words in common come first, then those
/// of the same topic, then an order that the id of the question fixes. No model
/// is asked, so it works while Claude is out.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/python_text.dart';

/// With the right one.
const optionCount = 4;

/// Drops "the", "and" and "is" without a long list.
const _leastLetters = 4;

const _plainWords = {
  'what', 'which', 'when', 'where', 'does', 'that', 'this', 'with', 'from', //
  'into', 'each', 'they', 'them', 'their', 'than', 'then', 'only', 'also',
  'more', 'most', 'your', 'have', 'been', 'were', 'will', 'would', 'should',
};

/// The options of a question as shown, and the place of the right one.
typedef Options = (List<String> shown, int answer);

Set<String> _wordsOf(DeckCard card) => {
  for (final word in tokenize('${card.front} ${card.back}'))
    if (lengthOf(word) >= _leastLetters && !_plainWords.contains(word)) word,
};

double _overlap(Set<String> one, Set<String> other) {
  final all = one.union(other).length;
  return all == 0 ? 0 : one.intersection(other).length / all;
}

/// The order that [seed] gives to [text]; hex sorts as the bytes do.
String _orderOf(String seed, String text) =>
    sha256.convert(utf8.encode('$seed\x00$text')).toString();

/// [items] in an order that [seed] fixes.
List<String> mixedBy(String seed, Iterable<String> items) {
  final keys = {for (final item in items) item: _orderOf(seed, item)};
  return [...items]..sort((one, other) => keys[one]!.compareTo(keys[other]!));
}

/// The back of [card] and up to three others of [pool], mixed by [seed].
///
/// A back with which the question is too tall for a phone gives way to the next
/// closest one.
Options optionsFor(DeckCard card, List<DeckCard> pool, String seed) {
  final mine = _wordsOf(card);
  final ranked =
      [
        for (final (at, other) in pool.indexed)
          if (other.id != card.id && other.back != card.back)
            (
              back: other.back,
              overlap: _overlap(mine, _wordsOf(other)),
              isFar: other.topic.stem != card.topic.stem ? 1 : 0,
              order: _orderOf(seed, other.back),
              at: at,
            ),
      ]..sort((one, other) {
        for (final found in [
          other.overlap.compareTo(one.overlap),
          one.isFar.compareTo(other.isFar),
          one.order.compareTo(other.order),
        ]) {
          if (found != 0) return found;
        }
        return one.at.compareTo(other.at);
      });
  final chosen = <String>[];
  for (final back in {for (final one in ranked) one.back}) {
    if (chosen.length == optionCount - 1) break;
    if (questionFits(card.front, [card.back, ...chosen, back])) {
      chosen.add(back);
    }
  }
  final shown = mixedBy(seed, [card.back, ...chosen]);
  return (shown, shown.indexOf(card.back));
}

/// Whether [card] with the options [shown] is a question that fits a phone.
bool isGoodQuestion(DeckCard card, List<String> shown) =>
    shown.length > 1 && questionFits(card.front, shown);
