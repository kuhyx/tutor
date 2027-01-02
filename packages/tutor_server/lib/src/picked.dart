/// A right answer is never followed by "why?" or "say it again".
///
/// The app sends a box that a choice filled as `A: <choice> (picked option)`.
///
/// - A typed right answer to the open check ends it ([endOnPass]): a new check
///   in the same turn, and each question to say it again, are taken out.
/// - A tap may be a guess, so alone it passes nothing. The model hears that
///   first ([tapNotes]), and [refuseTap] takes the pass, the mastery and the
///   end of the card out of the turn. One new question follows, that uses the
///   idea on a fresh case (kuhy, 2026-10-15: "redundant"), and it is typed.
///
/// A tap on any box counts: a turn with a check asks nothing else. Since
/// 2026-10-17 a check has no choices, so only an old one can be tapped.
library;

// The parts of a pattern are no sentences.
// ignore_for_file: missing_whitespace_between_adjacent_strings

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

final RegExp _tapped = pythonRegExp(
  r'^A: .*\(picked option\)[ \t]*$',
  multiLine: true,
);

/// The next question when the one of the model only asks to say it again.
const newCase =
    'Now a new case: pick one example the idea applies to that we have not '
    'used yet, and give the concrete answer the idea gives for it.';

const _note =
    'check_answer: TAPPED - the learner answered the open check by tapping '
    'one of its choices. A tap alone never passes (rule 14). If it is wrong, '
    'grade it not yet as usual. If it is right, leave check_result null, say '
    'it is right in one sentence, and pose ONE new question as `check` that '
    'applies the same idea to a FRESH concrete case (a new value, line or '
    'example, one concrete answer, `choices` []). Never ask why, to say it '
    'in a sentence, to type it, or to restate it, and do not say the tap may '
    'be a guess. Grade that new case next turn; a right answer ends the check';

const _noteQuestion =
    'tapped: the learner tapped a choice. If it is right, say so and move '
    'on: if the point still needs proof, the next question applies the idea '
    'to a fresh concrete case (one concrete answer). Never ask why, to say '
    'it in a sentence or to type it again (rule 14)';

/// Tells the model that its pass of a tap did not count.
const tapRefused =
    'Your last check_result passed a TAPPED choice. The app does not count a '
    'tap: the check is still open with a new case posed; grade the answer to '
    'it';

/// Tells the model that its further question was taken out.
const askDropped =
    'The learner TYPED a right answer and you passed it: the check is over. '
    'The app dropped the further ask in that turn; never ask for the same '
    'point again';

/// To say again, to give a reason or to type what was just answered, in the
/// languages of the decks.
final RegExp _restate = pythonRegExp(
  r'\bwhy\b|\bin (?:one|a) (?:short )?sentence\b|\bown words\b|'
  r'\bsay (?:it|that|this)\b|\btype (?:it|that|this|the)\b|\brestate\b|'
  r'\bexplain (?:why|your|it|that)\b|\blike the card\b|'
  r'\bdlaczego\b|\bczemu\b|\buzasadni|\bwłasnymi słowami\b|\bswoimi słowami\b|'
  r'\bpowiedz to\b|\bjak w karcie\b|\bjednym zdaniem\b',
  ignoreCase: true,
);

/// A sentence that calls the tap a guess or asks for the answer again.
final RegExp _guessRemark = pythonRegExp(
  r'[^.!?\n]*(?:\bguess|\ba tap\b|\btapp|\bpicked\b|\bfrom (?:the )?options\b|'
  r'\bone (?:short )?why\b|\btyped\b|\bown words\b|\bin your words\b|'
  r'\bhear it\b|\bin (?:one|a) (?:short )?sentence\b|'
  'zgad|kliknię|wybrać z listy|z listy|uzasadni|własnym tekstem)'
  r'[^.!?\n]*[.!?]?\s*',
  ignoreCase: true,
);

/// Whether an answer in [text] came from a tap.
bool isTapped(String text) => _tapped.hasMatch(text);

/// What the model is told about this reply: nothing without a tap.
List<String> tapNotes({required bool isTap, bool isCheckOpen = true}) => [
  if (isTap && isCheckOpen) _note,
  if (isTap && !isCheckOpen) _noteQuestion,
];

/// Whether [question] asks to say again, or to explain, what was answered.
bool isRestate(String question) => _restate.hasMatch(question);

/// Sets [field] in both copies of a turn.
void _both(Json logged, Json message, String field, Object? value) {
  logged[field] = value;
  message[field] = value;
}

/// Takes the questions to say it again, and their choices, out of both copies.
List<String> _dropRestates(Json logged, Json message) {
  final questions = logged['questions'] as List<Object?>? ?? const [];
  final given = logged['choices'] as List<Object?>? ?? const [];
  // No choices at all: one empty list for each question.
  final isBare = given.isEmpty;
  final dropped = <String>[];
  final kept = <Object?>[];
  final choices = <Object?>[];
  for (final (at, question) in questions.indexed) {
    final text = pythonStrOf(question);
    if (isRestate(text)) {
      dropped.add(text);
      continue;
    }
    kept.add(question);
    choices.add(isBare || at >= given.length ? <Object?>[] : given[at]);
  }
  if (dropped.isEmpty) return const [];
  _both(logged, message, 'questions', kept);
  _both(logged, message, 'choices', choices);
  return dropped;
}

/// A typed pass of the open check ends it; true when something was taken out.
///
/// [check] is as before the turn. What goes stays in the log, so a replay
/// builds the same.
bool endOnPass(Json logged, Json message, CheckState check) {
  final isPass = switch (logged['check_result']) {
    {'passed': final passed} => pythonTruthOf(passed),
    _ => false,
  };
  if (!check.isOpen || !isPass) return false;
  var isCut = false;
  if (logged['check'] case final posed?) {
    logged['check_dropped_on_pass'] = posed;
    _both(logged, message, 'check', null);
    isCut = true;
  }
  final dropped = _dropRestates(logged, message);
  if (dropped.isNotEmpty) logged['questions_dropped'] = dropped;
  return isCut || dropped.isNotEmpty;
}

void _cutGuessRemark(Json logged, Json message) {
  final text = textOr(logged['message']);
  final kept = pythonStrip(text.replaceAll(_guessRemark, ''));
  if (kept.isEmpty || kept == pythonStrip(text)) return;
  logged['message'] = message['text'] = kept;
}

/// Takes out of the turn after a tap all that a tap must not earn; true when
/// the model had passed it.
///
/// "Not yet" stands: a wrong tap is a wrong answer. Else the check stays open
/// with one new case: the question of the model, or [newCase] if that only
/// asks to say it again. [logged] is for the transcript, [message] for the
/// page.
bool refuseTap(Json logged, Json message, CheckState check) {
  if (pythonTruthOf(logged['concepts_mastered'])) {
    logged['concepts_refused'] = logged['concepts_mastered'];
    logged['concepts_mastered'] = <Object?>[];
  }
  if (pythonTruthOf(logged['card_done'])) {
    logged['card_done'] = false;
    logged['card_done_tapped'] = true;
  }
  final result = logged['check_result'] as Json?;
  if (result != null) {
    if (!pythonTruthOf(result['passed'])) return false;
    logged['check_result_refused'] = result;
    _both(logged, message, 'check_result', null);
  }
  var posed = logged['check'] as Json? ?? const {};
  if (posed.isEmpty || isRestate(pythonStrOf(posed['question'] ?? ''))) {
    if (posed.isNotEmpty) logged['check_restate_replaced'] = posed;
    posed = {'question': newCase, 'concept': check.concept};
  }
  _both(logged, message, 'check', {...posed, 'choices': <Object?>[]});
  // The new case is the only question.
  _dropRestates(logged, message);
  _cutGuessRemark(logged, message);
  return result != null;
}
