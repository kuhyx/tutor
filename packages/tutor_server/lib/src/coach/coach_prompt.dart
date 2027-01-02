/// What the coach tells the model, and the forms of its answers.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/store.dart';

const _flag = <String, Object?>{'type': 'boolean'};
const _shownTurns = 16;

/// A reply.
final Json replyForm = objectForm({
  'reply_md': textForm,
  'rung': textForm,
  'belief': textForm,
});

/// The grade of an explanation.
final Json gradeForm = objectForm({
  'mechanism_ok': _flag,
  'missing': textForm,
  'retired': _flag,
});

/// The operations that a problem needed.
final Json cardsForm = objectForm({
  'entries': listForm(textForm),
  'proposals': listForm(
    objectForm({
      'name': textForm,
      'aliases': listForm(textForm),
      'properties': listForm(textForm),
    }),
  ),
});

/// Follows the rules of the coach itself.
const replyRules =
    '\n'
    '\n'
    '# Reply format (the relay checks every point and re-asks on a violation)'
    '\n'
    'Answer with JSON: reply_md (markdown for kuhy), rung, belief.\n'
    '- ONE question or ONE instruction per reply, at the end. Never two '
    'question marks.\n'
    '- rung: "H0".."H3" when the reply is a hint at that rung, else "". One '
    'rung per\n'
    '  reply, the smallest that helps; climb only on a hint request or a '
    'failed run.\n'
    "- Never name an operation, structure or algorithm before kuhy's first "
    'code\n'
    '  unless kuhy named it first. Never write code kuhy could paste, and '
    'never\n'
    "  use the problem's own names in code; toy snippets use unrelated data."
    '\n'
    "- belief: the wrong belief kuhy opened with, in kuhy's words, when kuhy "
    'stated\n'
    '  one and you have not recorded it; else "".\n'
    '- No emoji. Never answer your own question.';

/// The first message of a session.
const openerAsk =
    'Session start. Restate the problem in at most 3 sentences, then ask ONE '
    'calibration question: is the problem or the tool unclear? Do not hint. '
    'The app already shows the starter code: leave it out and do not mention '
    'it.';

/// When he wants to see the solution.
const revealNote =
    'kuhy typed reveal. Walk the solution line by line, tied to the hint '
    'rungs seen so far. End with one instruction for kuhy.';

/// When the turns are used up.
const budgetNote =
    '[app: budget reached] Reply with a summary of at most 2 lines and ask '
    'for a full attempt.';

/// Asks for the grade of his explanation.
const exitAsk =
    'kuhy says the problem is solved and explains it. Judge ONLY whether the '
    'explanation states the key mechanism. mechanism_ok true/false, missing: '
    'the missing step in a few words (empty when ok), retired: whether kuhy '
    'corrected the opening belief (false when there is none).';

/// Asks what is wrong with the belief he began with.
const beliefAsk =
    'Quote this belief kuhy opened with and ask what is wrong with it now. '
    'End with that one question.';

/// Asks for the operations that the problem needed.
const cardsAsk =
    'Post-mortem. entries: the toolbox operations this problem needed, '
    'exactly as named in the toolbox. proposals: an operation the problem '
    'needed that the toolbox lacks, with properties taken ONLY from the '
    'property vocabulary.';

/// The prompt of one turn: where [state] is, the end of the chat and his
/// [message]. [retry] is what was wrong with the last reply.
String turnAsk(
  Json state,
  String message, {
  String note = '',
  String retry = '',
}) {
  final thread = (state['thread']! as List<Object?>).cast<Json>();
  final tail = [
    for (final said in thread.skip(max(0, thread.length - _shownTurns)))
      '${said['mine'] == true ? 'kuhy' : 'coach'}: ${said['md']}',
  ].join('\n');
  final belief = state['belief']! as String;
  final where = {
    'kind': state['kind'],
    'language': state['lang'],
    'rung_so_far': state['rung'],
    'turns_used': state['turns'],
    'code_seen': state['code_seen'],
    'last_run_failed': state['failed'],
    'revealed': state['revealed'],
  };
  return [
    'State: ${pythonJsonEncode(where)}',
    'Conversation:\n$tail',
    if (belief.isNotEmpty) 'Recorded opening belief: $belief',
    pythonStrip('$note\nkuhy: $message'),
    if (retry.isNotEmpty) 'Your previous reply was rejected: $retry Fix it.',
  ].join('\n\n');
}
