/// A stored card as a card of a deck, whose topic is its module. So the rules
/// of the deck, the prompts and the gates are the same for both.
///
/// A write never fails because of a card that it did not touch: the rule that a
/// card fits a phone holds only for those that it makes or changes.
library;

import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';

/// [module] as a topic; without prefixes any id is fine.
Topic topicOf(Module module) => Topic(
  module.id,
  module.title,
  module.prefixes.isEmpty ? const [''] : module.prefixes,
);

/// [card] as a deck file holds it.
Json rawCard(String id, CardRecord card) => {
  'id': id,
  'front': card.front,
  'back': card.back,
  'source': card.source,
  'excerpt': card.excerpt,
  'requires': card.requires,
  if (card.mnemonic.isNotEmpty) 'mnemonic': card.mnemonic,
  if (card.code.isNotEmpty) 'code': card.code,
  if (card.visual.isNotEmpty) 'visual': card.visual,
};

/// [card] as a card of [module], or a [CardError] with what is wrong.
///
/// Without [fit] it may be too tall for a phone: one that is read, not written.
DeckCard asDeckCard(
  String id,
  CardRecord card,
  Module module, {
  bool fit = true,
}) => cardOf(rawCard(id, card), topicOf(module), '${module.id}/$id', fit: fit);

/// Throws a [CardError] unless each card of the subject is good, and each
/// required one is there and never loops.
///
/// Only the [changed] ones must fit a phone; each live one without [changed].
void checkCards(
  Map<String, CardRecord> cards,
  Map<String, Module> modules, [
  Set<String>? changed,
]) => checkRequires([
  for (final MapEntry(key: id, value: card) in cards.entries)
    asDeckCard(
      id,
      card,
      modules[card.module] ??
          (throw CardError('$id: no module ${card.module}')),
      fit: changed?.contains(id) ?? !card.isSuspended,
    ),
]);
