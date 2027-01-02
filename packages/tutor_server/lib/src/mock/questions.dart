/// The questions "what does this print".
///
/// The right option is what the program really prints in the sandbox, so that
/// no model decides it. A model writes new ones; the saved and the built-in
/// ones fill a paper when it is away or gives too few.
library;

import 'dart:io';
import 'dart:math';

import 'package:code_runner/code_runner.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/coach/solution_run.dart' show RunCode;
import 'package:tutor_server/src/mock/first_snippets.dart';
import 'package:tutor_server/src/mock/more_snippets.dart';
import 'package:tutor_server/src/mock/snippet.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// How many a paper has.
const _count = 10;
const _asked = 12;
const _mostCode = 1200;
const _mostOutput = 160;
const _mostTopic = 40;
const _wrong = 3;
const _saved = 200;

final Json _form = objectForm({
  'questions': listForm(
    objectForm({
      'topic': textForm,
      'code': textForm,
      'wrong_outputs': listForm(textForm),
    }),
  ),
});

const _rules =
    "You write Python 3.14 'what does this print' multiple-choice questions "
    'for a timed test. Each: a short deterministic snippet (3-10 lines, no '
    'input, no randomness, no imports beyond the standard library, no '
    'time/dates) that prints exactly what a careful reader can work out; '
    '`topic` is two words. `wrong_outputs`: three plausible but different '
    'wrong outputs a student might pick from a classic misconception '
    '(mutable defaults, slicing, scope, integer division, sort stability, '
    'dict order, string methods, comprehension, generators, rounding, copy '
    'vs reference). Do not state the right output.';

// The runner calls a function, and a question has none.
const _probe = '\n\ndef _probe(x):\n    return x\n';

/// The questions of one data folder.
class Questions {
  /// Saved in the folder [root]; [runCode] is the sandbox, and [warn] gets a
  /// line for the log.
  new(Directory root, {required this.warn, this.runCode = runExamples})
    : file = File('${root.path}/mock_bank.json');

  /// The questions that a model wrote.
  final File file;

  /// Gets a line for the log.
  final void Function(String line) warn;

  /// The sandbox.
  final RunCode runCode;

  /// What [code] prints; null when it fails or takes too long.
  Future<String?> outputOf(String code) async {
    final [got] = await runCode('python3', '$code$_probe', 'def _probe(x):', [
      const Example(1, {'x': 0}, 0),
    ]);
    return got.ok ? pythonStrip(got.stdout) : null;
  }

  /// The question that [snippet] makes; null when it is of no use.
  Future<Json?> checked(Snippet snippet) async {
    final code = pythonStrip(snippet.code);
    if (code.isEmpty || lengthOf(snippet.code) > _mostCode) return null;
    final right = await outputOf(snippet.code);
    if (right == null || right.isEmpty || lengthOf(right) > _mostOutput) {
      return null;
    }
    final wrong = {
      for (final option in snippet.wrong.map(pythonStrip))
        if (option.isNotEmpty &&
            option != right &&
            lengthOf(option) <= _mostOutput)
          option,
    };
    if (wrong.length < _wrong) return null;
    final topic = firstChars(pythonStrip(snippet.topic), _mostTopic);
    return {
      'topic': topic.isEmpty ? 'python' : topic,
      'code': code,
      'correct': right,
      'wrong': [...wrong.take(_wrong)],
    };
  }

  List<Json> _read() {
    if (!file.existsSync()) return [];
    try {
      if (pythonJsonDecodeBytes(file.readAsBytesSync())
          case final List<Object?> saved) {
        return [...saved.whereType<Json>()];
      }
    } on FormatException catch (error) {
      warn('the saved questions are unreadable: ${error.message}');
    } on FileSystemException catch (error) {
      warn('the saved questions are unreadable: ${error.message}');
    }
    return [];
  }

  void _save(List<Json> questions) {
    file.parent.createSync(recursive: true);
    File('${file.path}.tmp')
      ..writeAsStringSync(
        pythonJsonEncode([
          ...questions.skip(max(0, questions.length - _saved)),
        ]),
      )
      ..renameSync(file.path);
  }

  /// New ones from [model], maybe fewer than asked for.
  Future<List<Json>> _written(AskModel model) async {
    final said = await model(_rules, 'Write $_asked questions.', _form);
    final made = <String, Json>{};
    for (final item in said['questions'] as List<Object?>? ?? const []) {
      if (item is! Json) continue;
      final wrong = item['wrong_outputs'];
      final question = await checked(
        Snippet(
          pythonStrOf(item['topic'] ?? ''),
          pythonStrOf(item['code'] ?? ''),
          wrong is List ? [...wrong.map(pythonStrOf)] : const [],
        ),
      );
      if (question != null) {
        made.putIfAbsent(question['code']! as String, () => question);
      }
    }
    return [...made.values];
  }

  /// Ten for one paper, those of [model] first, and what to tell the learner.
  Future<({List<Json> questions, List<String> notes})> assemble(
    AskModel model,
    Random chance,
  ) async {
    final notes = <String>[];
    var fresh = const <Json>[];
    try {
      fresh = await _written(model);
    } on Object catch (error) {
      // A paper never waits for a model.
      warn('no new questions for a mock: $error');
      notes.add('Model unavailable: questions come from the saved bank.');
    }
    if (fresh.isNotEmpty) _save([..._read(), ...fresh]);
    final chosen = {
      for (final question in fresh.take(_count)) question['code']: question,
    };
    if (chosen.length == _count) {
      return (questions: [...chosen.values], notes: notes);
    }
    // A built-in one runs only when its turn comes.
    final rest = <Object>[..._read(), ...firstSnippets, ...moreSnippets]
      ..shuffle(chance);
    for (final one in rest) {
      if (chosen.length == _count) break;
      final question = one is Snippet ? await checked(one) : one as Json;
      if (question != null) {
        chosen.putIfAbsent(question['code'], () => question);
      }
    }
    return (questions: [...chosen.values], notes: notes);
  }

  /// Ten built-in ones whose program is not in [used], on as many topics as
  /// there are.
  Future<List<Json>> builtIn(Random chance, Set<String> used) async {
    final pool = [
      for (final one in [...firstSnippets, ...moreSnippets])
        if (!used.contains(one.code)) one,
    ]..shuffle(chance);
    final first = <String, Snippet>{};
    for (final one in pool) {
      first.putIfAbsent(one.topic, () => one);
    }
    final chosen = <Json>[];
    for (final one in {...first.values, ...pool}) {
      if (chosen.length == _count) break;
      if (await checked(one) case final question?) chosen.add(question);
    }
    return chosen;
  }
}
