/// The `mock` requests: a timed test of questions about Python, a palindrome
/// task and SQL.
///
/// The keys stay on the server. `start` gives a paper and `next` the clock of
/// its next section; `answer` keeps an answer, also one that waited offline;
/// `run` shows an output without a verdict; `finish` grades all; `get` gives
/// the paper again. A `start` without `blocks`, from an older app, has one
/// clock for all.
library;

import 'dart:math';

import 'package:code_runner/code_runner.dart';
import 'package:focus_project/focus_project.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/coach/solution_run.dart' show RunCode;
import 'package:tutor_server/src/mock/grades.dart';
import 'package:tutor_server/src/mock/palindrome.dart';
import 'package:tutor_server/src/mock/paper.dart';
import 'package:tutor_server/src/mock/paper_maker.dart';
import 'package:tutor_server/src/mock/paper_store.dart';
import 'package:tutor_server/src/mock/questions.dart';
import 'package:tutor_server/src/mock/sql_tasks.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/sql_handlers.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/sql/drill_desk.dart';
import 'package:tutor_server/src/sql/drill_view.dart';
import 'package:tutor_server/src/state_files.dart';
import 'package:tutor_server/src/store.dart';

/// How long after the end an answer still counts, in ms.
const _grace = 90000;

Never _refuse(String why) => throw RequestError(.badRequest, 'mock: $why');

/// Serves `mock`.
class MockHandler {
  /// On the drills of [desk]; an answer counts for [projects].
  const new(
    this.desk,
    this.projects, {
    this.runCode = runExamples,
    this.newId = newStateId,
    this.chance,
  });

  /// The drills.
  final DrillDesk desk;

  /// The focus projects.
  final FocusProjects projects;

  /// The sandbox.
  final RunCode runCode;

  /// Makes an id.
  final String Function() newId;

  /// What decides; null for a real one.
  final Random? chance;

  /// By the kind of the request.
  Map<String, RequestHandler> get byKind => {
    'mock': (context) => switch (context.body['op']) {
      'start' => _start(context),
      'next' => _next(context),
      'answer' => _answer(context),
      'run' => _run(context),
      'finish' => _finish(context),
      _ => _get(context),
    },
  };

  PaperStore _store(RequestContext context) => PaperStore(
    context.engine.store.root,
    warn: (line) => context.parts.log('WARNING', line),
  );

  int _ms(RequestContext context) => (context.parts.now() * 1000).truncate();

  Paper _load(PaperStore store, RequestContext context) =>
      switch (context.body['mock_id']) {
        final String id => store.load(id),
        _ => _refuse("'mock_id' is required"),
      };

  MockTask _task(Paper paper, RequestContext context) {
    final id = context.body['task'];
    if (id == null) _refuse("'task' is required");
    return paper.tasks.firstWhere(
      (one) => one.shown['id'] == id,
      orElse: () => _refuse('unknown task ${pythonReprOf(id as String)}'),
    );
  }

  /// A paper that waits, or a new one.
  Future<Json> _start(RequestContext context) async {
    final (store, ms) = (_store(context), _ms(context));
    final minutes = context.body['minutes']! as int;
    final paper = (store.take() ?? await _make(store, context))
      ..start(ms, minutes);
    if (context.body['blocks'] == true) paper.cut(minutes, ms);
    store.save(paper);
    return paper.shown;
  }

  Future<Paper> _make(PaperStore store, RequestContext context) {
    final outages = OutageLog(store.root, warn: store.warn);
    final ask = context.engine.all.models.ask;
    return PaperMaker(
      store,
      Questions(store.root, warn: store.warn, runCode: runCode),
      SqlTasks(desk, warn: store.warn),
      chance: chance,
      newId: newId,
    ).make((rules, prompt, form) async {
      final away = outages.current(context.parts.now());
      if (away != null) throw ClaudeUnavailable(away.reason, away.end);
      return await ask(rules, prompt, form);
    });
  }

  Future<Json> _next(RequestContext context) async {
    final store = _store(context);
    final paper = _load(store, context);
    final section = context.body['block'] as int?;
    if (!paper.hasSections || section == null) {
      _refuse("'next' needs a paper in sections and its 'block'");
    }
    if (paper.result == null) {
      if (!paper.canOpen(section)) _refuse('that section cannot start yet');
      if (paper.open(section, _ms(context))) store.save(paper);
    }
    return paper.shown;
  }

  Future<Json> _answer(RequestContext context) async {
    final store = _store(context);
    final paper = _load(store, context);
    final task = _task(paper, context).shown['id']! as String;
    final ms = context.body['ts'] as int? ?? _ms(context);
    final isLate = paper.result != null || ms > paper.deadlineOf(task) + _grace;
    if (!isLate) {
      paper.answer(task, context.body['answer']! as String, ms);
      store.save(paper);
    }
    await beatSql(projects, context);
    return {'ok': true, 'late': isLate};
  }

  Future<Json> _run(RequestContext context) async {
    final answer = context.body['answer']! as String;
    if (answer.isEmpty && context.body['mock_id'] != null) {
      _refuse("'answer' is required");
    }
    final paper = _load(_store(context), context);
    final (:shown, :key) = _task(paper, context);
    await beatSql(projects, context);
    switch (shown['section']) {
      case 'sql':
        final id = key['drill']! as String;
        final got = runJson(await desk.ask(() => desk.run(id, answer), id: id));
        return {
          for (final name in const ['ok', 'error', 'columns', 'rows'])
            name: got[name],
        };
      case 'py_code':
        final results = await PalindromeTask.of(key['palin']! as String)
            .run(answer, runCode, isGraded: false);
        return {
          'ok': results.every((one) => one['ok'] == true),
          'examples': results,
        };
      default:
        _refuse('only code and SQL tasks can be run');
    }
  }

  /// Grades once: a second request gets the same grades.
  Future<Json> _finish(RequestContext context) async {
    final store = _store(context);
    final paper = _load(store, context);
    if (paper.result case final result?) return result;
    final result = await Grades(desk, runCode).of(paper, _ms(context));
    paper.data['result'] = result;
    store.save(paper);
    return result;
  }

  Future<Json> _get(RequestContext context) async =>
      _load(_store(context), context).shown;
}
