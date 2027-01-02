/// Help on a card that he was taught but keeps failing.
///
/// The tutor is told how often he failed it in a row and his last reviews. The
/// `start` of the transcript says `struggle`, so a resumed session gets the
/// same prompt.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';

const _lastReviews = 10;
const _ratings = ['Again', 'Hard', 'Good', 'Easy'];

/// What the tutor is told: how often it failed in a row, and the last answers.
typedef Struggle = ({int count, List<Answer> reviews});

Struggle _gather(SubjectSource source, String card) {
  final all = source.curriculum;
  final state = all.fold().card(source.subject, card);
  final found = all.subjects.cards(source.subject)[card];
  final skipped = state.reviews.length - _lastReviews;
  return (
    count: found == null ? 0 : state.struggle(found.rev),
    reviews: [...state.reviews.skip(skipped < 0 ? 0 : skipped)],
  );
}

Struggle _briefOf(CardSource source, String card) {
  if (source is! SubjectSource) {
    throw bad('help on a struggling card needs a curriculum subject');
  }
  if (!source.curriculum.fold().card(source.subject, card).taught) {
    throw bad('$card is not taught yet: help is for a card already learned');
  }
  return _gather(source, card);
}

/// The card that a session opens, and with [isStruggling] what is known of its
/// failures.
///
/// A card that was never taught is refused before the pick, so the gate of the
/// module never answers for it.
(DeckCard, Struggle?) openCard(
  CardSource source,
  String? card, {
  required bool isStruggling,
}) {
  if (!isStruggling) return (source.pick(card), null);
  if (card == null) throw bad('help on a struggling card needs the card');
  if (source is SubjectSource &&
      source.curriculum.subjects.cards(source.subject).containsKey(card)) {
    _briefOf(source, card);
  }
  final opened = source.pick(card);
  return (opened, _briefOf(source, opened.id));
}

/// The same again when [transcript] started as such a session.
Struggle? resumedStruggle(CardSource source, String card, File transcript) {
  final lines = const LineSplitter().convert(transcript.readAsStringSync());
  final first = lines.isEmpty ? null : jsonDecode(lines.first);
  return first is Json && first['struggle'] == true && source is SubjectSource
      ? _gather(source, card)
      : null;
}

String _when(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(0, 16);

/// What the system prompt says of [found].
String struggleSection(Struggle found) {
  final lines = [
    for (final (at, rating) in found.reviews)
      '- ${_when(at)}: ${_ratings[rating - 1]}\n',
  ].join();
  return '# Struggling card\n'
      'The learner rated Again ${found.count} times in a row on this card in '
      'review (rule 16). Its last reviews, oldest first:\n'
      '${lines.isEmpty ? '(none)\n' : lines}\n';
}
