/// What the edits of cards share: the parts of a subject that an edit changes,
/// and the checks before they are written.
library;

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/coverage.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/stored_card.dart';

/// An edit that is not done, as [message] says.
RequestError refusal(String message) => RequestError(.editRefused, message);

/// [text] on one line.
String oneLine(String text) => splitWords(text).join(' ');

/// The subject, its plan and its cards, as an edit reads them.
typedef Staged = ({Meta meta, Plan plan, Map<String, CardRecord> cards});

/// The id of a new card of [module]: its [front] after the prefix.
String newCardId(Module module, String front, Map<String, CardRecord> cards) =>
    slugOf('${module.prefixes.firstOrNull ?? ''}$front', taken: cards.keys);

/// The module that [ref] names by its id or its title.
Module moduleNamed(Plan plan, String ref) {
  final want = casefold(oneLine(ref));
  return plan.modules
          .where((one) => one.id == want || casefold(one.title) == want)
          .firstOrNull ??
      (throw refusal(
        'unknown topic ${reprOf(ref)}; topics are: '
        '${plan.modules.map((one) => one.id).join(', ')}',
      ));
}

/// Counts the live cards of each module of [plan] again.
void countCards(Plan plan, Map<String, CardRecord> cards) {
  for (final module in plan.modules) {
    module.cards = liveCards(cards.values, module.id);
  }
}

/// [checkCards] on the cards of [staged]; the [changed] ones must fit a phone.
void checkStaged(Staged staged, Iterable<String> changed) {
  final modules = {for (final one in staged.plan.modules) one.id: one};
  try {
    checkCards(staged.cards, modules, {...changed});
  } on CardError catch (error) {
    throw refusal(error.message);
  }
}

/// Where the card [id] stands in the `requires` of the others.
Json placesOf(String id, Map<String, CardRecord> cards) => {
  for (final MapEntry(key: other, value: card) in cards.entries)
    if (card.requires.contains(id)) other: card.requires.indexOf(id),
};
