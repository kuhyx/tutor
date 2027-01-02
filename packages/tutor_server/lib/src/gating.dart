/// Which cards of a deck are open.
///
/// A card that `requires` others opens when those are done. The loader makes
/// sure that the ids exist and never loop, so a card that is not done is always
/// open somewhere.
library;

import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

/// The ids of [requires] that are not [done], and not [waived] either.
List<String> missingOf(
  Iterable<String> requires,
  Set<String> done, [
  Set<String> waived = const {},
]) => [
  for (final id in requires)
    if (!done.contains(id) && !waived.contains(id)) id,
];

/// A request for a card that the deck does not let him have.
RequestError _refused(String why) => RequestError(.badRequest, why);

/// Throws a [RequestError] with what is missing when [card] is locked.
void refuseLocked(
  DeckCard card,
  Set<String> done,
  String action, [
  Set<String> waived = const {},
]) {
  final need = missingOf(card.requires, done, waived);
  if (need.isNotEmpty) {
    throw _refused(
      'cannot $action ${reprOf(card.id)}: '
      'locked until ${need.join(', ')} are done',
    );
  }
}

/// The first card that is not done, not [skip] and not locked.
DeckCard? firstOpen(List<DeckCard> deck, Set<String> done, {String skip = ''}) {
  for (final card in deck) {
    if (!done.contains(card.id) &&
        card.id != skip &&
        missingOf(card.requires, done).isEmpty) {
      return card;
    }
  }
  return null;
}

/// The card that a start opens: [id] if it is open, else the first open one.
DeckCard pickFromDeck(List<DeckCard> deck, Set<String> done, String? id) {
  if (id == null || id.isEmpty) {
    return firstOpen(deck, done) ?? (throw _refused('no unfinished card left'));
  }
  final card = deck.where((card) => card.id == id).firstOrNull;
  if (card == null) throw _refused('unknown card ${reprOf(id)}');
  refuseLocked(card, done, 'start');
  return card;
}

/// Each card, done or not, and what still locks it.
List<Json> deckListing(
  List<DeckCard> deck,
  Set<String> done, [
  Set<String> waived = const {},
]) => [
  for (final card in deck)
    {
      'id': card.id,
      'front': card.front,
      'topic': card.topic.title,
      'done': done.contains(card.id),
      'requires': card.requires,
      'missing': missingOf(card.requires, done, waived),
      'locked': missingOf(card.requires, done, waived).isNotEmpty,
    },
];

/// What the tutor reads when it ends a card that is still locked.
String refusedNote(DeckCard card, List<String> need) =>
    'card_done refused: ${card.id} stays open until the learner has done '
    '${need.join(', ')}; keep teaching, the learner can switch cards.';
