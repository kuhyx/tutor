/// The path of questions of a card, as the tutor reads it.
///
/// A part of the prompt that the learner never sees. It is advice: kuhy wants
/// the tutor to react to what the learner does when he leaves it (2026-11-21).
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';

const _head =
    '# Suggested interrogation path\n'
    "A stronger model planned this card's questioning in advance. Read it "
    'before your first question and keep it in mind. These are SUGGESTIONS, '
    'not a script: you do not have to follow them, and the rules above win '
    'over them. When the learner deviates (knows more, misunderstands '
    'something else, asks their own question, answers unexpectedly), react to '
    'what they actually wrote instead of returning to the next step here. '
    'Never read the path out or mention that it exists.\n';

const _noTyped =
    'typed follow-up after a correct pick: NOT needed. When the learner taps '
    'the right option, accept it and move on to the next step; do not ask them '
    'to type the same answer or a why for it (that is redundant on this card). '
    'The final check stays as rule 5 says.';

const _typed =
    'follow-up after a correct pick: useful here. Ask ONE new question that '
    'applies the same idea to a fresh concrete case (a new value, line or '
    'example) with one concrete answer. Never ask why, to type it or to '
    'restate the pick.';

String _listed(String label, Object? items) => switch (items) {
  final List<Object?> rows when rows.isNotEmpty =>
    '$label:\n${[for (final row in rows) '- ${pythonStrOf(row)}\n'].join()}',
  _ => '',
};

/// The part of the prompt for [path]; empty when the card has none yet.
///
/// `typed_follow_up: false` answers "redundant" (2026-10-15): after a correct
/// pick the tutor asked him to type the same answer again.
String pathSection(Json? path) {
  if (path == null || path.isEmpty) return '';
  String said(String name) =>
      pythonStrOf(path.containsKey(name) ? path[name] : '');
  return [
    _head,
    'opening question: ${said('opening')}\n',
    _listed('probes (tell knowing from guessing)', path['probes']),
    if (pythonTruthOf(path['misconception'])) ...[
      'likely misconception: ${pythonStrOf(path['misconception'])}\n',
      'correction: ${pythonStrOf(path['correction'])}\n',
    ],
    _listed('hint ladder (weakest first)', path['hints']),
    _listed('state these, never ask the learner to guess', path['tell']),
    'pass criterion: ${said('pass_criterion')}\n',
    if (path['typed_follow_up'] == false) _noTyped else _typed,
    '\n\n',
  ].join();
}
