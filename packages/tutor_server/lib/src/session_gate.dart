/// The gate of a module at the doors that never pick a card.
///
/// The pick and the mark refuse a module that the guard of LeetCode or the
/// plan keeps shut. The same holds here for a reply on the live card, a
/// resume, a question after the end, and the tutor's own end of a card. A
/// session from before its module shut never goes on teaching it.
library;

import 'dart:io';

import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/gating.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/subject_rules.dart';

/// Whether [card] may not be taught now. Only the first lesson is held: what
/// he was taught once is always open.
bool isRefused(CardSource source, String card) {
  if (source is! SubjectSource) return false;
  final all = source.curriculum;
  final subject = source.subject;
  final fold = all.fold();
  if (fold.taughtIds(subject).contains(card)) return false;
  final cards = all.subjects.cards(subject);
  final found = cards[card];
  if (found == null) return false;
  if (all.phase.refused(subject, [found.module]).isNotEmpty) return true;
  final plan = all.subjects.plan(subject);
  final module = plan?.module(found.module);
  if (plan == null || module == null) return false;
  return module.waiting.isNotEmpty ||
      !isUnlocked(View(subject, plan, cards), module, fold);
}

/// Throws the refusal of the pick when the live [card] may not be taught now.
void refuseLive(CardSource source, String card) {
  if (isRefused(source, card)) source.pick(card);
}

/// What keeps [card] from its end: the cards that it requires, else its module.
List<String> blockersOf(CardSource source, DeckCard card) {
  final need = missingOf(
    card.requires,
    source.done().keys.toSet(),
    source.waived(),
  );
  if (need.isNotEmpty) return need;
  return [if (isRefused(source, card.id)) card.topic.stem];
}

/// Throws the refusal of the pick when the session in [transcript] has a new
/// card while an old one is due.
void holdResume(
  CardSource source,
  File transcript, {
  required void Function(String) warn,
}) {
  final replay = SessionReplay.of(transcript, warn: warn);
  if (replay != null && source is SubjectSource) {
    source.holdNew(replay.conversation.cardId);
  }
}
