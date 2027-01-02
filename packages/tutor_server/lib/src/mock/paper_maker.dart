/// Makes the paper of a mock: ten questions, a palindrome and three SQL tasks.
library;

import 'dart:math';

import 'package:tutor_server/src/mock/palindrome.dart';
import 'package:tutor_server/src/mock/paper.dart';
import 'package:tutor_server/src/mock/paper_store.dart';
import 'package:tutor_server/src/mock/questions.dart';
import 'package:tutor_server/src/mock/sql_tasks.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/state_files.dart';
import 'package:tutor_server/src/store.dart';

/// The forms of the palindrome task for the papers that wait, in turn.
const List<PalindromeTask> _turns = [.subsequence, .substring, .subsequence];

/// Makes papers.
class PaperMaker {
  /// For [store], of [questions] and of [sql].
  new(
    this.store,
    this.questions,
    this.sql, {
    Random? chance,
    this.newId = newStateId,
  }) : chance = chance ?? Random.secure();

  /// The papers that there are.
  final PaperStore store;

  /// Makes the questions.
  final Questions questions;

  /// Chooses the SQL tasks.
  final SqlTasks sql;

  /// What decides.
  final Random chance;

  /// Makes an id.
  final String Function() newId;

  /// A new paper, for which [model] writes questions and a drill. Its clock
  /// does not run yet.
  Future<Paper> make(AskModel model) async {
    final (asked, drills) = await (
      questions.assemble(model, chance),
      sql.pick(chance, store.recentDrills(), model: model),
    ).wait;
    return _paper(
      asked.questions,
      PalindromeTask.values[chance.nextInt(PalindromeTask.values.length)],
      drills.tasks,
      [...asked.notes, ...drills.notes],
    );
  }

  /// Makes a paper of saved material at [ms], without a model, and lets it
  /// wait; gives its id.
  Future<String> stock(int ms) async {
    final used = store.used();
    final drills = await sql.pick(chance, {
      ...used.drills,
      ...store.recentDrills(),
    });
    final paper = _paper(
      await questions.builtIn(chance, used.programs),
      _turns[store.waiting % _turns.length],
      drills.tasks,
      drills.notes,
    )..start(ms, 0);
    store.stock(paper);
    return paper.id;
  }

  Paper _paper(
    List<Json> questions,
    PalindromeTask palindrome,
    List<MockTask> sql,
    List<String> notes,
  ) {
    final tasks = [
      for (final (at, one) in questions.indexed) _question(at + 1, one),
      (shown: palindrome.shown, key: {'id': 'pc1', 'palin': palindrome.word}),
      ...sql,
    ];
    return Paper({
      'id': newId(),
      'started_ms': 0,
      'deadline_ms': 0,
      'minutes': 0,
      'tasks': [for (final task in tasks) task.shown],
      'private': [for (final task in tasks) task.key],
      'answers': <String, Object?>{},
      'notes': notes,
    });
  }

  MockTask _question(int number, Json question) {
    final right = question['correct']! as String;
    final options = [
      right,
      ...(question['wrong']! as List<Object?>).cast<String>(),
    ]..shuffle(chance);
    return (
      shown: {
        'id': 'mq$number',
        'section': 'py_mcq',
        'title': 'Python $number',
        'topic': question['topic'],
        'prompt_md': 'What does this print?',
        'code': question['code'],
        'options': options,
      },
      key: {'id': 'mq$number', 'key': options.indexOf(right)},
    );
  }
}
