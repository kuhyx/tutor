/// The requests about the plan of today.
///
/// A step that the PC saw done is ticked without a tap:
/// - `coach`: today a session about the problem `target` came to its end;
/// - `sql_lesson`: today a lesson about `target` ended with its summary;
/// - `mock`: a mock ended today. For the target `review` that was ten minutes
///   ago, the time it takes to read the result: the app opens it by itself;
/// - `cards`: no review of the subject `target` is due, and he had one of its
///   cards today.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/no_card.dart';
import 'package:tutor_server/src/relay/day_plan.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_rules.dart';
import 'package:tutor_server/src/subject_store.dart';

const int _timeToRead = 10 * 60000;

/// Serves `plan_today` and `plan_step_done`.
const Map<String, RequestHandler> planHandlers = {
  'plan_today': _today,
  'plan_step_done': _stepDone,
};

DayPlan _planOf(RequestContext context) => DayPlan.of(
  context.engine.store.root,
  localDay(context.parts.now()).day,
  context.parts.log,
);

Future<Json> _today(RequestContext context) async =>
    _view(context, _planOf(context));

Future<Json> _stepDone(RequestContext context) async {
  final (plan, id) = (_planOf(context), context.body['id']! as String);
  if (!plan.steps.any((step) => step['id'] == id)) {
    throw RequestError(.badRequest, 'plan: unknown step ${pythonReprOf(id)}');
  }
  if (!plan.done.contains(id)) plan.tick([id]);
  return _view(context, plan);
}

Json _view(RequestContext context, DayPlan plan) {
  final ticked = plan.done.toSet();
  final sight = _Sight(context);
  final seen = [
    for (final step in plan.steps)
      if (!ticked.contains(step['id']) && sight.isDone(step))
        step['id']! as String,
  ];
  if (seen.isNotEmpty) {
    ticked.addAll(seen);
    try {
      plan.tick(seen);
    } on FileSystemException catch (error) {
      context.parts.log('WARNING', 'the plan cannot be written: $error');
    }
  }
  final open = plan.steps.where((step) => !ticked.contains(step['id']));
  return {
    'date': localDay(context.parts.now()).day,
    'steps': [
      for (final step in plan.steps)
        {...step, 'done': ticked.contains(step['id'])},
    ],
    'current': open.firstOrNull?['id'],
  };
}

/// What the PC can see of today.
class _Sight {
  new(this.context);

  final RequestContext context;

  late final double _now = context.parts.now();
  late final ({String day, double from, double until}) _day = localDay(_now);

  bool isDone(Json step) {
    final target = step['target'];
    return switch (step['kind']) {
      'coach' => _rows(
        'lc_sessions',
      ).any((row) => row['slug'] == target && _isToday(row['exit_ms'])),
      'sql_lesson' => _rows(
        'sql_lessons',
      ).any((row) => row['topic'] == target && _isToday(row['mastered_ms'])),
      'mock' => _rows('mocks').any(
        (row) => switch (row['result']) {
          {'finished_ms': final int ended} when _isToday(ended) =>
            target != 'review' || _ms - ended >= _timeToRead,
          _ => false,
        },
      ),
      'cards' => _isStudied('$target'),
      _ => false,
    };
  }

  int get _ms => (_now * 1000).truncate();

  bool _isToday(Object? ms) =>
      ms is int &&
      (_day.from * 1000).truncate() <= ms &&
      ms < (_day.until * 1000).truncate();

  Iterable<Json> _rows(String name) sync* {
    final folder = Directory('${context.engine.store.root.path}/$name');
    if (!folder.existsSync()) return;
    for (final file in folder.listSync().whereType<File>()) {
      if (!file.path.endsWith('.json')) continue;
      final Object? row;
      try {
        row = readJson(file);
      } on Exception catch (error) {
        context.parts.log('WARNING', '${file.path} is not readable: $error');
        continue;
      }
      if (row is Json) yield row;
    }
  }

  bool _isStudied(String subject) {
    final all = context.engine.all;
    final View view;
    try {
      final plan = all.subjects.plan(subject);
      if (plan == null) return false;
      view = View(subject, plan, all.subjects.cards(subject));
    } on RequestError catch (error) {
      context.parts.log('WARNING', 'a step of the plan: $error');
      return false;
    }
    final fold = all.fold();
    return dueNow(view, fold, _ms).isEmpty &&
        fold.cards.entries.any(
          (entry) =>
              entry.key.$1 == subject && _times(entry.value).any(_isToday),
        );
  }

  static List<int?> _times(CardFold card) => [
    card.taughtAt,
    ...card.newAt,
    for (final (at, _) in card.reviews) at,
  ];
}
