/// Claude's check of a card that was taught without him.
///
/// The pick opens such a card before any new one. Its session asks one
/// question first and teaches nothing. The first graded check of that session
/// decides: passed, the card keeps its memory; else the tutor taught it in
/// full, so it counts as taught again and failed, and comes back in a day.
///
/// A card that ends with a free or the local model is taught but unchecked.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/store.dart';

const _again = 1;
const _section =
    '# This card was covered without a tutor\n'
    'The learner read this card (or a weaker model taught it) while you were '
    'unavailable. It counts as taught but is unchecked. Do NOT teach it '
    "first: on your first turn pose ONE check question on the target card's "
    'answer, in `check`, with a one-line greeting. If the learner passes, '
    'confirm in a sentence and end the card (card_done) without re-teaching. '
    'If not, teach the card in full as usual, then end it.\n'
    '\n';

/// Whether [card] waits for Claude's check; never on a free model.
bool isUnchecked(CardSource source, String card) =>
    !isFreeBackend &&
    source is SubjectSource &&
    source.curriculum.fold().card(source.subject, card).unchecked;

/// What the system prompt says of the check of [card]; empty for none.
String checkSection(CardSource source, String card) =>
    isUnchecked(source, card) ? _section : '';

/// Whether the first graded check of [session] passed; [turn] is the last one.
bool _isFirstPassed(SubjectSource source, String session, Json turn) {
  final file = source.store.transcript(session);
  final lines = file.existsSync()
      ? pythonSplitLines(file.readAsStringSync())
      : const <String>[];
  final turns = [
    for (final line in lines)
      if (pythonStrip(line).isNotEmpty)
        if (pythonJsonDecode(line) case {
          'type': 'tutor',
          'turn': final Json said,
        })
          said,
    turn,
  ];
  for (final said in turns) {
    if (said['check_result'] case final Json result) {
      return pythonTruthOf(result['passed']);
    }
  }
  return false;
}

/// The tutor ended [card] with [turn].
///
/// [isLocal]: the local model ended it, which is no check of Claude.
void endCard(
  CardSource source,
  String card,
  String session,
  Json turn, {
  bool isLocal = false,
}) {
  if (source is! SubjectSource) {
    source.mark(card, session, isDone: true);
    return;
  }
  if (isLocal) {
    markByHand(source, card, session, isDone: true, isLocal: true);
    return;
  }
  final all = source.curriculum;
  final ref = (source.subject, card);
  final wasUnchecked = isUnchecked(source, card);
  if (wasUnchecked && _isFirstPassed(source, session, turn)) {
    all.log.append([all.events.checked(ref, all.clock())]);
    return;
  }
  source.mark(card, session, isDone: true);
  // After the lesson: the log is read by time.
  final at = all.clock() + 1;
  if (wasUnchecked) {
    final rev = all.subjects.cards(source.subject)[card]!.rev;
    all.log.append([
      all.events.review(ref, rating: _again, shown: at, at: at, rev: rev),
      all.events.checked(ref, at + 1),
    ]);
  } else if (isFreeBackend) {
    all.log.append([all.events.unchecked(ref, at, 'free')]);
  }
}

/// The learner says whether [card] is done.
///
/// [isLocal]: the local model taught it in [session], so it stays unchecked.
void markByHand(
  CardSource source,
  String card,
  String session, {
  required bool isDone,
  bool isLocal = false,
}) {
  source.mark(card, session, isDone: isDone);
  if (!isDone || !(isFreeBackend || isLocal) || source is! SubjectSource) {
    return;
  }
  final all = source.curriculum;
  final by = isFreeBackend ? 'free' : 'local';
  all.log.append([
    all.events.unchecked((source.subject, card), all.clock() + 1, by),
  ]);
}
