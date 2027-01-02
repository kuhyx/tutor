/// The cards from before the subjects: the deck of the repo and
/// `progress.json`, while the data folder has not moved.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/gating.dart';
import 'package:tutor_server/src/profile.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

/// The subject of the deck, and the one of a request that names none.
const deckSubject = 'automation';

/// The deck of the repo.
class DeckSource implements CardSource {
  /// The cards [deck], with the progress in [store].
  const new(this.store, this.profile, this.deck);

  /// The one in the folder [repo]; `TUTOR_DECK_DIR` moves the cards.
  factory ofRepo(
    Store store,
    Directory repo, {
    Map<String, String>? environment,
  }) {
    final said = (environment ?? Platform.environment)['TUTOR_DECK_DIR'] ?? '';
    final folder = '${repo.path}/subjects/$deckSubject';
    final raw = pythonJsonDecodeBytes(
      File('$folder/profile.json').readAsBytesSync(),
    );
    return DeckSource(
      store,
      Profile.of(raw! as Json),
      loadDeck(Directory(said.isEmpty ? '$folder/deck' : said)),
    );
  }

  /// The progress.
  final Store store;

  @override
  final Profile profile;

  /// The cards.
  final List<DeckCard> deck;

  @override
  String get subject => deckSubject;

  @override
  List<DeckCard> cards() => deck;

  @override
  Map<String, String> done() => {
    if (store.progress()['cards_done'] case final Json done)
      for (final MapEntry(key: id, value: row) in done.entries)
        id: switch (row) {
          {'session': final String session} => session,
          _ => '',
        },
  };

  @override
  Set<String> waived() => const {};

  @override
  DeckCard pick(String? id, {String skip = '', String opened = ''}) {
    final done = {...this.done().keys};
    if (skip.isEmpty || (id != null && id.isNotEmpty)) {
      return pickFromDeck(deck, done, id);
    }
    return firstOpen(deck, done, skip: skip) ??
        (throw const RequestError(.noCardLeft, 'no unfinished card left'));
  }

  @override
  void mark(String card, String session, {required bool isDone}) =>
      isDone ? store.finishCard(card, session) : store.unfinishCard(card);

  @override
  List<String> mastered() => store.mastered();

  @override
  Json? path(String card) => null;

  @override
  List<String> master(List<String> names, String card, String session) =>
      store.master(names, card, session);
}
