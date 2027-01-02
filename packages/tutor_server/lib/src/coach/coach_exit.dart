/// The end of a talk: he says how his solution works, and then what was wrong
/// with the belief that he began with.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/coach/coach_prompt.dart';
import 'package:tutor_server/src/coach/coach_state.dart';
import 'package:tutor_server/src/coach/coach_talk.dart';
import 'package:tutor_server/src/coach/gates.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

const _mostSentences = 3;

Json _held(String note) => {'held': true, 'note': note};

/// What the answer to [text] holds, which he sent at [ms] to say that he solved
/// the problem of [state].
Future<Json> explained(CoachTalk talk, Json state, String text, int ms) async {
  if (!const ['ran_ok', 'revealed', 'no_examples'].any(state.has)) {
    return _held('[run your solution on the examples first]');
  }
  if (countSentences(text) > _mostSentences) {
    return _held('[say it in at most 2 sentences: the key mechanism]');
  }
  final exit = state.exit;
  final grade = await _grade(talk, state, text);
  state
    ..say(text, isMine: true)
    ..['phase'] = 'exit'
    // The plan of the day reads it.
    ..putIfAbsent('exit_ms', () => ms);
  if (exit['step'] == 'explain') {
    return await _mechanism(talk, state, text, grade);
  }
  if (pythonTruthOf(grade['retired'])) return await _finish(talk, state);
  if (_isLastTry(exit)) {
    exit['belief_open'] = true;
    return await _finish(talk, state);
  }
  return await _askBelief(talk, state, text);
}

bool _isLastTry(Json exit) {
  final tries = (exit['tries']! as int) + 1;
  exit['tries'] = tries;
  return tries >= mostTries;
}

/// The grade only steers this talk and its summary, and nothing is stored from
/// it. So the local model may give it while Claude is away.
Future<Json> _grade(CoachTalk talk, Json state, String text) async {
  final belief = state.textOf('belief');
  final (grade, _) = await talk.model(
    await talk.rulesOf(state),
    '$exitAsk\n\nStep: ${state.exit['step']}\n'
    'Opening belief: ${belief.isEmpty ? 'none' : belief}\n'
    "kuhy's code:\n${state['last_code']}\nkuhy: $text",
    gradeForm,
  );
  return grade;
}

Future<Json> _mechanism(
  CoachTalk talk,
  Json state,
  String text,
  Json grade,
) async {
  final exit = state.exit;
  final isRight = pythonTruthOf(grade['mechanism_ok']);
  if (!isRight && !_isLastTry(exit)) {
    final missing = firstChars(pythonStrOf(grade['missing'] ?? ''), 200);
    return await _followUp(
      talk,
      state,
      text,
      '[app: the explanation misses: $missing. Ask for that step with '
      'ONE question; do not state it.]',
      {'ok': false, 'missing': missing},
    );
  }
  exit['partial'] = !isRight;
  if (state.textOf('belief').isEmpty) return await _finish(talk, state);
  exit
    ..['step'] = 'belief'
    ..['tries'] = 0;
  return await _askBelief(talk, state, text);
}

Future<Json> _askBelief(CoachTalk talk, Json state, String text) {
  final belief = state['belief'];
  return _followUp(talk, state, text, '[app: $beliefAsk Belief: $belief]', {
    'ok': true,
    'belief': belief,
  });
}

Future<Json> _followUp(
  CoachTalk talk,
  Json state,
  String text,
  String note,
  Json exit,
) async {
  final got = await talk.reply(state, text, (
    ceiling: state.rung,
    said: text,
    note: note,
    isFree: state.has('revealed'),
  ));
  state.say(got.text);
  return {'reply_md': got.text, 'exit': exit};
}

Future<Json> _finish(CoachTalk talk, Json state) async {
  state['phase'] = 'done';
  state.exit['step'] = 'done';
  final summary = _summary(state);
  state.say(summary);
  await talk.log(state, 'session_end', {
    'solved': state['ran_ok'],
    'revealed': state['revealed'],
  });
  return {
    'exit': {'ok': true, 'summary_md': summary},
  };
}

String _summary(Json state) {
  final (gate, exit, rung) = (state.gate, state.exit, state.rung);
  final forced = gate.has('forced') ? ', forced' : '';
  final rows = [
    ['step', 'what you showed', 'rung used'],
    ['Requirements', '${gate['tries']} incomplete list(s)$forced', '-'],
    [
      'Code',
      if (state.has('ran_ok'))
        '${state['runs'] ?? 0} run(s), passing'
      else
        'not passing',
      if (rung >= 0) 'H$rung' else 'none',
    ],
    [
      'Explanation',
      if (exit.has('partial'))
        'mechanism missing after 3 tries'
      else
        'mechanism',
      '-',
    ],
    [
      'Belief',
      if (state.textOf('belief').isEmpty)
        'none recorded'
      else if (exit.has('belief_open'))
        'still open'
      else
        'corrected',
      '-',
    ],
  ];
  final [head, ...lines] = [for (final row in rows) '| ${row.join(' | ')} |'];
  return [head, '|---|---|---|', ...lines].join('\n');
}
