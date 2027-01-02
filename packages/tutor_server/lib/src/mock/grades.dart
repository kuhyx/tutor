/// The grades of a mock.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/coach/solution_run.dart' show RunCode;
import 'package:tutor_server/src/mock/palindrome.dart';
import 'package:tutor_server/src/mock/paper.dart';
import 'package:tutor_server/src/sql/drill_desk.dart';
import 'package:tutor_server/src/sql/drill_view.dart';
import 'package:tutor_server/src/store.dart';

const _mostFailed = 3;
const _noAnswer = 'No answer.';
final RegExp _digits = RegExp(r'^[0-9]+$');

/// Whether an answer is right, and what the app shows of it.
typedef _Grade = (bool isRight, Json detail);

/// Grades the answers.
class Grades {
  /// SQL runs on [desk], Python with [runCode].
  const new(this.desk, this.runCode);

  /// The drills.
  final DrillDesk desk;

  /// The sandbox.
  final RunCode runCode;

  /// The grades of [paper], which ends at [ms].
  Future<Json> of(Paper paper, int ms) async {
    final (tasks, answers) = (paper.tasks, paper.answers);
    final items = [
      for (final task in tasks)
        await _item(task, answers[task.shown['id']] ?? ''),
    ];
    final score = items.where((one) => one['correct']! as bool).length;
    return {
      'mock_id': paper.id,
      'score': score,
      'total': items.length,
      'percent': percentOf(score, items.length),
      'finished_ms': ms,
      'tasks': items,
    };
  }

  Future<Json> _item(MockTask task, String given) async {
    final (:shown, :key) = task;
    final section = shown['section'];
    final (isRight, detail) = switch (section) {
      'py_mcq' => _choice(task, given),
      'sql' => await _sql(key['drill']! as String, given),
      _ => await _code(key['palin']! as String, given),
    };
    return {
      'id': shown['id'],
      'section': section,
      'title': shown['title'],
      'topic': shown['topic'],
      'correct': isRight,
      'answer': given.isEmpty ? null : given,
      'detail': detail,
      if (!isRight && section == 'sql')
        'link': {'kind': 'lesson', 'topic': shown['topic']},
      if (!isRight && section == 'py_code')
        'link': {
          'kind': 'coach',
          'slug': PalindromeTask.of(key['palin']! as String).slug,
        },
    };
  }

  _Grade _choice(MockTask task, String given) {
    final options = task.shown['options']! as List<Object?>;
    final right = task.key['key']! as int;
    final number = _digits.hasMatch(given) ? int.tryParse(given) : null;
    final chosen = number != null && number < options.length ? number : null;
    return (
      chosen == right,
      {
        'options': options,
        'correct_option': right,
        'chosen': chosen,
        'output': options[right],
      },
    );
  }

  Future<_Grade> _sql(String drill, String given) async {
    if (pythonStrip(given).isEmpty) return (false, {'error': _noAnswer});
    final got = runJson(
      await desk.ask(() => desk.run(drill, given), id: drill),
    );
    return (
      got['ok'] == true && got['match'] == true,
      {
        for (final name in const [
          'error', 'columns', 'rows', 'expected_rows', 'cell_diff', //
          'extra_rows', 'missing_rows',
        ])
          name: got[name],
      },
    );
  }

  Future<_Grade> _code(String task, String given) async {
    if (pythonStrip(given).isEmpty) {
      return (
        false,
        {
          'passed': 0,
          'total': 0,
          'failed': const <Object?>[],
          'error': _noAnswer,
        },
      );
    }
    final results = await PalindromeTask.of(task)
        .run(given, runCode, isGraded: true);
    final failed = [
      for (final one in results)
        if (one['ok'] != true) one,
    ];
    return (
      failed.isEmpty,
      {
        'passed': results.length - failed.length,
        'total': results.length,
        'failed': [...failed.take(_mostFailed)],
      },
    );
  }
}

/// [score] of [total] in percent; a half goes to the even number.
int percentOf(int score, int total) {
  final (whole, left) = (100 * score ~/ total, 100 * score % total * 2);
  return left > total || left == total && whole.isOdd ? whole + 1 : whole;
}
