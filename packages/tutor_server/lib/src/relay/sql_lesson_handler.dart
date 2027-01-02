/// The request of a guided SQL lesson (`DOCS-contract-sql.md`).
///
/// A model asks and judges, but the database says what each query gives. A
/// concept is learned once he said its rule and then answered two fresh
/// queries right; the rule earns its cards.
library;

import 'dart:io';
import 'dart:math';

import 'package:focus_project/focus_project.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/sql_handlers.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/sql/card_seeder.dart';
import 'package:tutor_server/src/sql/drill_desk.dart';
import 'package:tutor_server/src/sql/drill_view.dart';
import 'package:tutor_server/src/sql/lesson_plan.dart';
import 'package:tutor_server/src/sql/lesson_turn.dart';
import 'package:tutor_server/src/state_files.dart';
import 'package:tutor_server/src/store.dart';

const _tries = 3;
const _checks = 2;
const _mostHistory = 20;
const _mostSaid = 120;

/// A turn and what its query gave.
typedef _Asked = ({LessonTurn turn, Json ran});

Never _refuse(String why) => throw RequestError(.badRequest, why);

List<Object?> _last(Object? list, int most) {
  final all = list! as List<Object?>;
  return [...all.skip(max(0, all.length - most))];
}

/// Serves `sql_lesson_turn`.
class SqlLessonHandler {
  /// On the drills of [desk]; an answer counts for [projects].
  const new(this.desk, this.projects, {this.newId = newStateId});

  /// The drills whose tables the lessons use.
  final DrillDesk desk;

  /// The focus projects.
  final FocusProjects projects;

  /// Makes an id of twelve hex signs.
  final String Function() newId;

  /// By the kind of the request.
  Map<String, RequestHandler> get byKind => {'sql_lesson_turn': _turn};

  Future<Json> _turn(RequestContext context) async {
    final body = context.body;
    final topic = body['topic']! as String;
    final (given, answer) = (
      body['lesson_id'] as String?,
      body['answer'] as String?,
    );
    if (given == null && answer != null) {
      _refuse('a new lesson takes no answer');
    }
    final folder = Directory('${context.engine.store.root.path}/sql_lessons');
    final state = given == null
        ? LessonState.start(topic)
        : _read(context, folder, given, topic);
    if (given != null && answer == null) {
      return {
        ...await _view(given, state, const {}),
        'thread': state.json['thread'],
      };
    }
    if (answer != null && state.pending == null) {
      _refuse('this lesson is finished');
    }
    final id = given ?? newId();
    final concept = state.concept;
    final asked = await _ask(context, state, answer);
    final shown = answer == null
        ? const <String, Object?>{}
        : _grade(state, asked.turn, answer);
    _Asked? next = asked;
    if (shown['advanced'] == true) {
      state.json.addAll({
        'index': state.index + 1,
        'phase': 'teach',
        'checks_left': 0,
      });
      next = state.index >= sqlLessonPlan[topic]!.length
          ? null
          : await _ask(
              context,
              LessonState({
                ...state.json,
                'pending': null,
                'history': <Object?>[],
              }),
              null,
            );
    }
    state.json['pending'] = switch (next) {
      null => null,
      (:final turn, :final ran) => {
        'question_md': turn.question,
        'query': turn.query,
        'rows': ran['rows'],
        'columns': ran['columns'],
      },
    };
    state.json['turn'] = (state.json['turn']! as int) + 1;
    _addToThread(state, answer, shown);
    final hasLearned = shown['summary_md'] != null;
    if (hasLearned) {
      state.json['mastered_ms'] = (context.parts.now() * 1000).truncate();
    }
    _write(folder, id, state);
    if (hasLearned) await _addCards(context, concept.title);
    if (answer != null) await beatSql(projects, context);
    return await _view(id, state, shown);
  }

  LessonState _read(
    RequestContext context,
    Directory folder,
    String id,
    String topic,
  ) {
    final files = StateFiles(
      folder,
      warn: (line) => context.parts.log('WARNING', line),
    );
    final json =
        files.read(id) ?? _refuse('unknown lesson ${pythonReprOf(id)}');
    if (json['topic'] != topic) {
      _refuse(
        'lesson ${pythonReprOf(id)} is not a ${pythonReprOf(topic)} lesson',
      );
    }
    // The old ones have no thread.
    json['thread'] ??= <Object?>[];
    return LessonState(json);
  }

  void _write(Directory folder, String id, LessonState state) {
    state.json['history'] = _last(state.json['history'], _mostHistory);
    state.json['thread'] = _last(state.json['thread'], _mostSaid);
    folder.createSync(recursive: true);
    File('${folder.path}/$id.tmp')
      ..writeAsStringSync(pythonJsonEncode(state.json))
      ..renameSync('${folder.path}/$id.json');
  }

  Future<Json> _tables(LessonState state) async {
    final id = state.concept.dataset;
    return tablesJson(
      (await desk.ask(() => desk.drills.drill(id), id: id)).tables,
    );
  }

  /// One turn that passed every check, and whose query ran.
  Future<_Asked> _ask(
    RequestContext context,
    LessonState state,
    String? answer,
  ) async {
    final tables = await _tables(state);
    final dataset = state.concept.dataset;
    var note = '';
    for (var left = _tries - 1; left >= 0; left--) {
      // The local model may answer in an outage of Claude: the query runs for
      // real, and code checks the turn.
      final (raw, _) = await context.engine.all.models.orLocal(
        lessonRules,
        lessonAsk(state, tables, answer, note),
        lessonForm,
      );
      var why = problemOf(raw, isAnswered: answer != null);
      if (why == null) {
        final turn = turnOf(raw);
        final ran = runJson(
          await desk.ask(() => desk.run(dataset, turn.query), id: dataset),
        );
        why =
            rejectionOf(turn, ran, state.pending) ??
            missingQuery(turn.question, state.earlier);
        if (why == null && answer != null) {
          why = badProbe(turn, state, answer);
          if (why != null && left == 0) {
            return (turn: plainProbe(turn, state, answer), ran: ran);
          }
        }
        if (why == null) return (turn: turn, ran: ran);
      }
      context.parts.log('WARNING', 'lesson turn rejected: $why');
      note = '\n\nYour previous reply was rejected: $why. Fix it.';
    }
    throw const RequestError(
      .modelError,
      'the model gave no valid lesson turn; try again',
      mayRetry: true,
    );
  }

  /// Puts the verdict of [turn] in [state]; gives what the app shows of it.
  Json _grade(LessonState state, LessonTurn turn, String answer) {
    final before = state.pending!;
    state.json['history'] = [
      ...state.history,
      {
        'query': before['query'],
        'rows': before['rows'],
        'answer': answer,
        'verdict': turn.verdict,
      },
    ];
    final isRight = turn.verdict == 'correct';
    final shown = <String, Object?>{
      if (turn.feedback.isNotEmpty) 'feedback_md': turn.feedback,
      if (isRight)
        'result': {'columns': before['columns'], 'rows': before['rows']},
    };
    if (state.phase != 'check') {
      if (isRight && turn.isMastered) {
        state.json.addAll({'phase': 'check', 'checks_left': _checks});
        shown['summary_md'] = turn.summary;
      }
    } else if (isRight) {
      state.json['checks_left'] = state.checksLeft - 1;
      shown['advanced'] = state.checksLeft == 0;
    } else {
      state.json.addAll({'phase': 'teach', 'checks_left': 0});
    }
    return shown;
  }

  /// Adds what both just said, as the chat shows it.
  void _addToThread(LessonState state, String? answer, Json shown) {
    state.json['thread'] = [
      ...state.json['thread']! as List<Object?>,
      if (answer != null) {'mine': true, 'md': answer},
      for (final key in ['feedback_md', 'result', 'summary_md'])
        if (shown[key] case final said?)
          {'mine': false, key == 'result' ? 'grid' : 'md': said},
      if (state.pending case final next?)
        {'mine': false, 'md': next['question_md']},
    ];
  }

  Future<Json> _view(String id, LessonState state, Json shown) async => {
    'lesson_id': id,
    'topic': state.topic,
    'turn': state.json['turn'],
    'progress': {
      'concept': state.concept.title,
      'index': state.index,
      'total': sqlLessonPlan[state.topic]!.length,
      'phase': state.phase,
      'checks_left': state.checksLeft,
    },
    'tables': await _tables(state),
    'question_md': ?state.pending?['question_md'],
    for (final key in ['feedback_md', 'summary_md', 'result']) key: ?shown[key],
    if (state.pending == null) 'done': true,
  };

  /// The cards are a bonus: the lesson is saved, so what fails is told only.
  Future<void> _addCards(RequestContext context, String concept) async {
    final log = context.parts.log;
    try {
      final got = await CardSeeder(
        context.engine.all,
        desk.query,
      ).teach(concept);
      if (got.added.isEmpty) return;
      log('INFO', 'sql cards for $concept: ${got.added.join(', ')}');
    } on Object catch (error) {
      log('ERROR', 'sql cards for $concept were not added: $error');
    }
  }
}
