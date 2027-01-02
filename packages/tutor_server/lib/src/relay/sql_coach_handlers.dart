/// The requests about SQL drills that ask a model: a hint and a new drill.
///
/// In an outage of Claude the local model may answer both: code checks the
/// hint, and the database runs the solution of a drill.
library;

import 'package:python_compat/python_compat.dart';
import 'package:sql_drills/sql_drills.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/sql/drill_desk.dart';
import 'package:tutor_server/src/sql/drill_view.dart';
import 'package:tutor_server/src/sql/tool_names.dart';
import 'package:tutor_server/src/store.dart';

const _tries = 3;
const _longestHint = 400;
const _specFields = [
  'title', 'topic', 'task_md', 'schema_sql', 'reference_sql', //
];
final Json _hintForm = objectForm({'question': textForm});
final RegExp _statement = pythonRegExp(
  r'\bselect\b.*?\bfrom\b|\b(?:insert\s+into|delete\s+from|drop\s+table'
  r'|update\s+\w+\s+set)\b',
  ignoreCase: true,
  dotAll: true,
);
const _hintRules =
    'You coach a student practising MySQL 8 for a timed test. Reply with ONE '
    'short Socratic question that nudges them toward the next step. Never '
    'give the answer, never write a SQL statement or a code block, never '
    'name the full solution. One question mark, at the end. Hints graduate '
    'from the smallest nudge upward: level 1 only points at the relevant '
    'rule, table or column and names NO function or syntax; level 2 names '
    'the concept area; from level 3 you may name a function, still as a '
    'question.';
// What a hint may say, from the first one on.
const _levels = [
  'point at the rule, table or column only; name no function or syntax',
  'name the concept area, still no function name',
  'you may now name the function or clause, as a question',
];

/// How a model writes a drill.
const drillRules =
    'You write one SQL practice drill for MySQL 8.0.33. schema_sql: CREATE '
    'TABLE and INSERT statements only (2-3 small tables, 5-12 rows each, '
    'with some NULLs and ties). reference_sql: ONE SELECT whose output order '
    'is fully determined (ORDER BY every tie). task_md: markdown naming the '
    'expected columns, their order and the row order. Use generic business '
    'wording; never a real company or product name.';

/// The form of a drill that a model writes.
final Json drillForm = objectForm({
  for (final name in _specFields) name: textForm,
});

/// The drill that a model wrote about [topic] as [raw], or the names of its
/// fields that are empty.
(Json, List<String> empty) writtenDrill(Json raw, String topic) => (
  {
    for (final name in _specFields) name: raw[name],
    'topic': topic,
    'kind': 'write',
  },
  [
    for (final name in _specFields)
      if (raw[name] case final String text when pythonStrip(text).isNotEmpty)
        ...const <String>[]
      else
        name,
  ],
);

/// Serves `sql_hint` and `sql_generate`.
class SqlCoachHandlers {
  /// The drills of [desk].
  const new(this.desk);

  /// The drills.
  final DrillDesk desk;

  /// By the kind of the request.
  Map<String, RequestHandler> get byKind => {
    'sql_hint': _hint,
    'sql_generate': _generate,
  };

  /// One question; an answer with code, or that is not one question, is asked
  /// for again.
  Future<Json> _hint(RequestContext context) async {
    final body = context.body;
    final id = body['id']! as String;
    final drill = await desk.ask(() => desk.drills.drill(id), id: id);
    final ask = _hintAsk(drill, body);
    final level = _levelOf(body);
    var note = '';
    for (var left = _tries; left > 0; left--) {
      final (raw, _) = await context.engine.all.models.orLocal(
        _hintRules,
        '$ask$note',
        _hintForm,
      );
      final question = pythonStrip(pythonStrOf(raw['question'] ?? ''));
      final why = _problem(question, level);
      if (why == null) return {'question': question};
      note =
          '\n\nYour previous reply was rejected: $why. Reply with ONE '
          'question.';
    }
    throw const RequestError(
      .modelError,
      'the model gave no usable hint; try again',
      mayRetry: true,
    );
  }

  /// A new drill that the database ran and took.
  Future<Json> _generate(RequestContext context) async {
    final (topic, difficulty) = (
      context.body['topic']! as String,
      context.body['difficulty']! as String,
    );
    final titles = [
      for (final meta in await desk.ask(desk.drills.list, needsDatabase: false))
        if (meta.topic == topic) meta.title,
    ];
    final ask =
        'Topic: $topic\nDifficulty: $difficulty\n'
        'Existing drills on this topic (write a different one): '
        '${titles.isEmpty ? 'none yet' : titles.join('; ')}';
    var (note, why) = ('', '');
    for (var left = _tries; left > 0; left--) {
      final (raw, _) = await context.engine.all.models.orLocal(
        drillRules,
        '$ask$note',
        drillForm,
      );
      final (spec, empty) = writtenDrill(raw, topic);
      if (empty.isNotEmpty) {
        why = 'fields missing or blank: ${empty.join(', ')}';
      } else {
        try {
          final made = await desk.ask(
            () => desk.save(DrillSpec.fromJson(spec)),
          );
          final saved = await desk.ask(() => desk.drills.drill(made), id: made);
          return metaJson(saved.meta);
        } on SpecError catch (error) {
          why = error.message;
          context.parts.log('WARNING', 'generated drill rejected: $why');
        }
      }
      note = '\n\nYour previous drill was rejected: $why. Fix it.';
    }
    throw RequestError(
      .modelError,
      'the drill was rejected: $why',
      mayRetry: true,
    );
  }
}

/// One more for each hint that he got already.
int _levelOf(Json body) => (body['history']! as List<Object?>).length + 1;

String? _problem(String question, int level) {
  if (question.isEmpty) return 'it was empty';
  if (lengthOf(question) > _longestHint) {
    return 'it was longer than $_longestHint characters';
  }
  if (question.contains('```') || _statement.hasMatch(question)) {
    return 'it contained SQL code';
  }
  if (question.indexOf('?') != question.length - 1) {
    return 'it was not exactly one question ending in a question mark';
  }
  return level < _levels.length && toolsNamed(question).isNotEmpty
      ? 'it named a function or syntax; a first hint only points at the rule'
      : null;
}

String _hintAsk(Drill drill, Json body) {
  final sql = body['sql']! as String;
  final asked = body['history']! as List<Object?>;
  final level = _levelOf(body);
  final note = _levels[level > _levels.length ? _levels.length - 1 : level - 1];
  return [
    'Task:\n${drill.task}',
    'Schema:\n${drill.schemaSql}',
    if (drill.query case final query? when query.isNotEmpty)
      'The student must predict the output of:\n$query',
    if (pythonStrip(sql).isEmpty)
      'The student has not written any SQL yet.'
    else
      "Student's SQL so far:\n$sql",
    if (body['last_result'] case final last?)
      'Last run:\n${pythonJsonEncode(last)}',
    if (asked.isNotEmpty)
      'Questions already asked (do not repeat):\n- ${asked.join('\n- ')}',
    'Hint level $level: $note.',
  ].join('\n\n');
}
