/// A refused end of a card never reaches the learner as "this card is done".
///
/// A card that it requires, or its module, can keep a card from its end, but
/// the draft of the model still says that it is finished. So the model is asked
/// once for another reply, which names what is in the way and offers the
/// switch. When that fails or ends the card again, a fixed text is shown: a
/// lock, and the question of that card or the title of the module. The draft is
/// only in the transcript.
library;

import 'dart:async';
import 'dart:io';

import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/free_retry.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/session_gate.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/trace.dart';
import 'package:tutor_server/src/turn.dart';
import 'package:tutor_server/src/weak_model.dart';

/// What a turn works on.
typedef Lesson = ({
  CardSource source,
  DeckCard card,
  Conversation talk,
  Store store,
});

/// The turn to show, how it came about, and what refused the end of the card in
/// its draft; [need] is empty when nothing did.
typedef Settled = ({TutorTurn turn, List<TraceStep> steps, List<String> need});

/// Whether [turn] ends its card. A tapped answer never does, nor does a
/// question after the end.
bool wantsEnd(TutorTurn turn, Conversation talk, {required bool isTap}) =>
    turn.isCardDone && !talk.isFollowUp && !isTap;

List<String> _fronts(CardSource source, List<String> need) {
  final fronts = {for (final card in source.cards()) card.id: card.front};
  return [for (final id in need) ?fronts[id]];
}

/// What is in the way, as the learner reads it.
List<String> _names(Lesson lesson, List<String> need) {
  final fronts = _fronts(lesson.source, need);
  return fronts.isEmpty ? [lesson.card.topic.title] : fronts;
}

String _lockText(List<String> names) => '\u{1F512} ${names.join(', ')}';

String _rewritePrompt(List<String> names, {required bool isModule}) {
  final shown = names.map((name) => '"$name"').join('; ');
  final why = isModule
      ? 'its module $shown is closed for now. Say $shown stays closed for now, '
            'and offer to switch to a card that is open.'
      : 'it builds on $shown, which the learner has not been taught. Say this '
            'card stays open until $shown is taught, name it exactly as '
            'quoted, and offer to switch to it now.';
  return 'Engine note: your card_done was refused. This card cannot be '
      'finished yet: $why Your last reply was NOT shown to the learner; write '
      'the reply to show instead. Never say this card is done or passed. Set '
      'card_done false. Repeat your check_result and low_effort for the '
      "learner's last answer unchanged.";
}

void _log(Lesson lesson, String draft, List<String> names, String outcome) =>
    lesson.store.log(lesson.talk.sessionId, {
      'type': 'card_done_rewrite',
      'draft': draft,
      'blockers': names,
      'outcome': outcome,
    });

/// Another reply in the place of a refused one; null when there is none.
Future<(TutorTurn, Reply)?> _rewritten(
  TutorSession session,
  String prompt,
  void Function(String) warn,
) async {
  void failed(Object error) =>
      warn('the rewrite of a refused end failed: $error; lock shown');
  try {
    final (turn, reply) = await session.ask(prompt);
    return turn.isCardDone ? null : (turn, reply);
  } on SessionError catch (error) {
    failed(error);
  } on ClaudeUnavailable catch (error) {
    failed(error);
  } on RequestError catch (error) {
    failed(error);
  } on TimeoutException catch (error) {
    failed(error);
  } on IOException catch (error) {
    failed(error);
  }
  return null;
}

/// Asks [prompt] and gives the turn that the learner sees.
Future<Settled> settle(
  TutorSession session,
  Lesson lesson,
  String prompt, {
  required bool isTap,
  required void Function(String) warn,
}) async {
  final (:source, :card, :talk, :store) = lesson;
  final (said, reply) = await askOrRetry(
    session,
    prompt,
    (event) => store.log(talk.sessionId, event),
  );
  final turn = endedOnPass(
    source.profile.diagrams ? said : said.withoutDiagram(),
    session.backend,
    talk.check,
    isTap: isTap,
  );
  final need = wantsEnd(turn, talk, isTap: isTap)
      ? blockersOf(source, card)
      : const <String>[];
  if (need.isEmpty) return (turn: turn, steps: reply.steps, need: need);
  final names = _names(lesson, need);
  final ask = _rewritePrompt(names, isModule: _fronts(source, need).isEmpty);
  final other = await _rewritten(session, ask, warn);
  _log(lesson, turn.message, names, other == null ? 'fallback' : 'rewritten');
  return (
    turn: other?.$1 ?? turn.onlyGrade(_lockText(names)),
    steps: other?.$2.steps ?? const [],
    need: need,
  );
}

/// What refuses the end of the card in [settled] now.
///
/// The module may have shut since the model answered. Then the lock hides the
/// draft in the [message] of the page too, and its check goes from [logged].
List<String> lateNeed(
  Lesson lesson,
  Settled settled,
  Json logged,
  Json message, {
  required bool isTap,
}) {
  if (settled.need.isNotEmpty) return settled.need;
  if (!wantsEnd(settled.turn, lesson.talk, isTap: isTap)) return const [];
  final need = blockersOf(lesson.source, lesson.card);
  if (need.isEmpty) return need;
  final names = _names(lesson, need);
  _log(lesson, '${message['text']}', names, 'late');
  message.addAll({
    'text': _lockText(names),
    'questions': <Object?>[],
    'choices': <Object?>[],
    'check': null,
  });
  logged['check'] = null;
  return need;
}
