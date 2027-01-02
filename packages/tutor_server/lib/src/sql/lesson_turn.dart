/// What the model of a guided SQL lesson is told and must answer, and the
/// checks of its answer.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/sql/lesson_plan.dart';
import 'package:tutor_server/src/sql/tool_names.dart';
import 'package:tutor_server/src/store.dart';

const _shownRows = 12;
const _shownTurns = 6;
const _verdicts = [
  'start', 'correct', 'wrong_prediction', 'wrong_reasoning', 'partial', //
];
const _wrong = {'wrong_prediction', 'wrong_reasoning', 'partial'};
const _texts = ['feedback_md', 'summary_md', 'question_md', 'query'];
final RegExp _pointsBack = pythonRegExp(
  '\\b(?:${const [
    'rewrite', 'earlier', 'previous(?:ly)?', 'above', 'before', //
    'same query', 'that query', 'last query', //
    r'q\d+', r'query \d+', r'question \d+', //
  ].join('|')})\\b',
  ignoreCase: true,
);
final RegExp _fence = pythonRegExp('```.*?```', dotAll: true);
final RegExp _word = pythonRegExp(r'\w+');

/// The form of a turn.
final Json lessonForm = objectForm({
  'verdict': {'type': 'string', 'enum': _verdicts},
  'feedback_md': textForm,
  'mastered': {'type': 'boolean'},
  'summary_md': textForm,
  'question_md': textForm,
  'query': textForm,
});

/// The rules of the lesson.
const lessonRules =
    'You are a Socratic MySQL 8 tutor guiding one learner through ONE '
    "concept at a time. The learner's tables are always shown to them; the "
    'REAL output of every query is computed by the database and given to you '
    'as ground truth. Never invent result rows.\n'
    '\n'
    'Each turn you ask ONE question: "which rows does this query return, and '
    'why (one sentence)?" with a single SELECT in `query` (it runs on the '
    'shown tables) that you also show in question_md in a ```sql fence. Do '
    'not put the result in question_md.\n'
    '\n'
    'Grade the PREDICTION and the REASONING against the real output and the '
    'concept goal. verdict: start (no answer yet), correct (prediction and '
    'reason both right), wrong_prediction, wrong_reasoning (right list, '
    'wrong or missing reason), partial. On anything but correct: do NOT give '
    'the answer, the rule or the result. Probe instead: a variant query that '
    'contradicts their model (e.g. the NOT(...) of it), a plain-language '
    'reframe ("if you do not know X, do you know not-X?"), or "fill the '
    'unknown both ways". Probes graduate from the smallest nudge upward: '
    'first point at the relevant rule, table or column; only if the learner '
    'is still stuck name the concept; never name a function or syntax '
    '(ROUND, CAST, FORMAT, ...) in a first probe. Then ask the next question '
    '(a new query that tests their repaired model). Confirm a rule only once '
    'the learner has stated it in their own words; set mastered=true only '
    'then (and verdict correct), with summary_md = a compact markdown '
    'summary table of the concept. Otherwise summary_md is "".\n'
    '\n'
    'The learner must never scroll back: a question that mentions an earlier '
    'query, answer or question ("rewrite Q6 so it works", "the earlier '
    'query") restates that query\'s SQL in full in a ```sql fence inside the '
    "same question_md, and quotes the learner's earlier answer if it relies "
    'on it. Never refer to an earlier turn by number alone.\n'
    '\n'
    'Mini-check phase: short fresh variant queries, one per turn; judge them '
    'the same way. Be brief, warm, concrete; no company names; feedback_md '
    'is 1-4 sentences ("" on the opening turn). query must be one SELECT, no '
    'semicolon chains, with a fully determined row order.';

/// One answer of the model that passed [problemOf].
typedef LessonTurn = ({
  String verdict,
  bool isMastered,
  String feedback,
  String summary,
  String question,
  String query,
});

/// The state of a lesson, as its file has it.
extension type LessonState(Json json) {
  /// A new one about [topic].
  new start(String topic)
    : json = {
        'topic': topic,
        'index': 0,
        'phase': 'teach',
        'checks_left': 0,
        'turn': 0,
        'pending': null,
        'history': <Object?>[],
        'thread': <Object?>[],
      };

  /// What it is about.
  String get topic => json['topic']! as String;

  /// Which concept of the topic.
  int get index => json['index']! as int;

  /// `teach`, or `check` once he said the rule.
  String get phase => json['phase']! as String;

  /// How many right answers `check` still needs.
  int get checksLeft => json['checks_left']! as int;

  /// The question that waits for an answer; null at the end.
  Json? get pending => json['pending'] as Json?;

  /// His answers before.
  List<Json> get history => (json['history']! as List<Object?>).cast<Json>();

  /// The concept now; the last one at the end.
  SqlConcept get concept {
    final plan = sqlLessonPlan[topic]!;
    return plan[min(index, plan.length - 1)];
  }

  /// The queries that he saw.
  List<String> get earlier => [
    for (final entry in history) entry['query']! as String,
    if (pending case final last?) last['query']! as String,
  ];
}

String _tableText(String name, Json table) {
  final columns = (table['columns']! as List<Object?>).join(', ');
  final rows = (table['rows']! as List<Object?>).take(_shownRows);
  final lines = [for (final row in rows) (row! as List<Object?>).join(' | ')];
  return '$name($columns):\n${lines.join('\n')}';
}

String _pastText(Json entry) =>
    '- query: ${entry['query']}\n'
    '  real output: ${pythonJsonEncode(entry['rows'])}\n'
    '  learner said: ${entry['answer']}\n'
    '  verdict: ${entry['verdict']}';

/// What the model is asked for one turn; without an [answer] for the first
/// question.
String lessonAsk(LessonState state, Json tables, String? answer, String note) {
  final (concept, history) = (state.concept, state.history);
  final pending = state.pending;
  final left = state.phase == 'check'
      ? ' (right answers still needed: ${state.checksLeft})'
      : '';
  final shown = [
    for (final MapEntry(:key, :value) in tables.entries)
      _tableText(key, value! as Json),
  ].join('\n\n');
  final past = [
    for (final entry in history.skip(max(0, history.length - _shownTurns)))
      _pastText(entry),
  ].join('\n');
  final about =
      'Concept: ${concept.title}\n'
      'Goal (never state it before the learner does): ${concept.goal}\n\n'
      'Phase: ${state.phase}$left\n\n'
      'Tables the learner sees:\n$shown\n\n'
      '${past.isEmpty ? '' : 'Recent turns:\n$past\n\n'}';
  final asked = answer == null || pending == null
      ? 'Opening question: there is no learner answer yet.'
      : 'Pending question:\n${pending['question_md']}\nReal output of its '
            'query (hidden from the learner): '
            '${pythonJsonEncode(pending['rows'])}\n'
            "Learner's answer:\n$answer";
  return '$about$asked$note';
}

/// What is wrong with the form of [raw]; null for nothing.
String? problemOf(Json raw, {required bool isAnswered}) {
  if (!_verdicts.contains(raw['verdict'])) {
    return 'verdict is not one of ${_verdicts.join(', ')}';
  }
  if (!_texts.every((name) => raw[name] is String)) {
    return 'feedback_md, summary_md, question_md and query must be strings';
  }
  bool isEmpty(String name) => pythonStrip(raw[name]! as String).isEmpty;
  for (final name in ['question_md', 'query']) {
    if (isEmpty(name)) return '$name is empty';
  }
  return isAnswered && raw['mastered'] == true && isEmpty('summary_md')
      ? 'mastered=true needs a summary_md table'
      : null;
}

/// The turn in [raw], which has no [problemOf].
LessonTurn turnOf(Json raw) {
  String text(String name) => pythonStrip(raw[name]! as String);
  return (
    verdict: raw['verdict']! as String,
    isMastered: raw['mastered'] == true,
    feedback: text('feedback_md'),
    summary: text('summary_md'),
    question: text('question_md'),
    query: text('query'),
  );
}

/// Whether [text] has a whole row of [rows], which is the answer.
bool _leaks(String text, List<Object?> rows) => rows.any(
  (row) =>
      row is List<Object?> &&
      row.length > 1 &&
      const [
        ' | ',
        '|',
        '\t',
        ', ',
        ',',
      ].any((sign) => text.contains(row.join(sign))),
);

/// Why the query or the texts of [turn] are of no use, as its query gave [ran];
/// null for nothing.
String? rejectionOf(LessonTurn turn, Json ran, Json? pending) {
  if (ran['ok'] != true) {
    return 'your query failed in MySQL (${ran['error'] ?? 'None'}); write a '
        'valid one';
  }
  final rows = ran['rows']! as List<Object?>;
  if (rows.isEmpty) {
    return 'your query returns no rows; use one with a non-empty result';
  }
  if (_leaks(turn.question, rows)) {
    return "question_md spells out the query's result; show the query only";
  }
  final isHidden = pending != null && turn.verdict != 'correct';
  return isHidden && _leaks(turn.feedback, pending['rows']! as List<Object?>)
      ? 'feedback_md reveals the previous result before a correct answer'
      : null;
}

String _squash(String sql) =>
    pythonStrip(sql.toLowerCase()).split(_gap).join(' ');

final RegExp _gap = pythonRegExp(r'\s+');

/// Why [question] points back to one of the [earlier] queries without its SQL;
/// null when it does not.
String? missingQuery(String question, List<String> earlier) {
  if (earlier.isEmpty || !_pointsBack.hasMatch(question)) return null;
  final shown = _squash(question);
  return earlier.any((query) => shown.contains(_squash(query)))
      ? null
      : 'question_md points at an earlier query but does not restate its '
            'SQL; restate it in full inline (the learner must never scroll)';
}

Set<String> _typed(LessonState state, String answer) => {
  for (final found in _word.allMatches(
    [
      answer,
      for (final entry in state.history) entry['answer']! as String,
    ].join(' ').toLowerCase(),
  ))
    found[0]!,
};

/// The functions and clauses of [text] that he did not type himself. SQL in a
/// fence is the next query and not prose.
List<String> _given(String text, Set<String> typed) => [
  for (final name in toolsNamed(text.replaceAll(_fence, ' ')))
    if (!typed.containsAll(name.split(' '))) name,
]..sort(compareByCodePoint);

/// Why [turn] is a bad first help after a wrong [answer]; null for nothing.
String? badProbe(LessonTurn turn, LessonState state, String answer) {
  final last = state.history.lastOrNull;
  if (!_wrong.contains(turn.verdict) || _wrong.contains(last?['verdict'])) {
    return null;
  }
  final given = _given(
    '${turn.feedback}\n${turn.question}',
    _typed(state, answer),
  );
  return given.isEmpty
      ? null
      : 'the first probe after a wrong answer named ${given.join(', ')}; it '
            'only points at the rule, table or column, naming no function or '
            'syntax';
}

/// [turn] with help that gives nothing away.
LessonTurn plainProbe(LessonTurn turn, LessonState state, String answer) => (
  verdict: turn.verdict,
  isMastered: turn.isMastered,
  feedback: 'Not quite. Look at the table and the rule above, then try again.',
  summary: turn.summary,
  question: _given(turn.question, _typed(state, answer)).isEmpty
      ? turn.question
      : '```sql\n${turn.query}\n```\n'
            'Which rows does this query return, and why (one sentence)?',
  query: turn.query,
);
