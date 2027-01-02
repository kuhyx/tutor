/// Writing one practice task: what the model is asked, and what is checked.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// The longest step of a task or a mock, in minutes.
const int longestStep = 15;

const _mostTitle = 80;
const _mostBrief = 2500;
const _mostCriteria = 4;
const _mostCriterion = 300;
const _mostStarter = 8000;
const _mostFiles = 3;
const _mostWhy = 300;

// A step of the brief: "1. (10 min) ...".
final RegExp _step = pythonRegExp(
  r'^\s*\d+[.)]\s+\((\d+) min\)\s+\S',
  multiLine: true,
);

/// The form of the answer.
final Json taskForm = objectForm({
  'fits': const {'type': 'boolean'},
  'why': textForm,
  'title': textForm,
  'brief_md': textForm,
  'criteria': listForm(textForm),
  'starter': textForm,
  'files': listForm(textForm),
});

const _kindRules = {
  'scenario':
      'Write a SCENARIO: a concrete situation a software engineer meets at '
      'work (a pull request to review, an estimate to give, a design to '
      'choose, a manager or colleague to answer), with the names, numbers and '
      'constraints filled in. kuhy answers what he would do and why. The best '
      "answer must need this module's ideas, and a plausible wrong answer must "
      'exist. starter is ""; files is [].',
  'own_code':
      "Write a task on kuhy's OWN repo, shown below: make him apply this "
      "module's ideas to that real code (find an instance, judge it, propose "
      'or sketch a change, estimate it, review a commit). Name real paths from '
      'the listing. files: up to 3 tracked paths from the listing the task is '
      'about (they are attached for you and the grader). starter is "".',
  'lab':
      "Write a LAB: a runnable Python 3 experiment that makes this module's "
      'claim visible in numbers (simulate, measure, train a tiny model, '
      'compare two approaches). starter: a complete script of at most 80 lines '
      'using only the standard library and numpy, which runs in under 20 '
      'seconds on a laptop CPU with no network and no files, prints its '
      'results, and leaves one clearly marked TODO for kuhy to fill in or a '
      'parameter to vary. The brief says what to change, what to run and what '
      'to explain from the output. files is [].',
};
const _rules =
    'You write ONE practice task for kuhy, a software engineer, on one '
    'module of a subject he studies with flashcards. Cards make him recall '
    "the module's ideas; the task makes him USE them, the way the module's "
    'sources argue. {rule}\n'
    '\n'
    'Return:\n'
    '- `fits`: false only when this kind of task cannot exercise this module '
    '(for instance a lab on a purely social or political argument); then '
    '`why` says so in one sentence and the other fields are empty.\n'
    '- `why`: "" when it fits.\n'
    '- `title`: at most 10 words.\n'
    '- `brief_md`: the task in markdown, at most 300 words: the situation, '
    'then the work as a numbered list of steps, then exactly what kuhy '
    'should hand in. Every step starts with its minutes, in this form in any '
    'language: `1. (10 min) Compare ...`. Each step takes at most {minutes} '
    'minutes in the worst case and leaves something written that he can go '
    'on from another day; the whole task may take longer.\n'
    '- `criteria`: 2-4 checks a good answer meets, each one sentence, '
    'grounded in the sources (these grade the answer; kuhy sees them only '
    'after a pass).\n'
    'Write in the language of the module. Never invent claims the sources do '
    'not make.';

/// A task within its limits; `shown` is what the app gets.
typedef PracticeTask = ({Json shown, List<String> files});

/// What the writer of a task of [kind] is told.
String taskRules(String kind) => _rules
    .replaceFirst('{rule}', _kindRules[kind]!)
    .replaceFirst('{minutes}', '$longestStep');

/// What breaks the rule of the steps in [brief]; null if nothing does.
String? stepsWrong(String brief) {
  final minutes = [
    for (final step in _step.allMatches(brief)) int.parse(step[1]!),
  ];
  if (minutes.isEmpty) {
    return 'brief_md has no numbered step in the form `1. (10 min) ...`.';
  }
  final most = minutes.reduce(max);
  if (most <= longestStep && minutes.reduce(min) >= 1) return null;
  return 'A step says $most minutes; every step takes 1 to $longestStep. '
      'Split the long ones.';
}

String _text(Json raw, String key, int most) =>
    firstChars(pythonStrip(textOr(raw[key])), most);

List<String> _texts(Object? raw, int most) => [
  if (raw is List<Object?>)
    for (final item in raw)
      if (firstChars(pythonStrip(pythonStrOf(item)), most) case final text
          when text.isNotEmpty)
        text,
];

/// The task in [raw]; else why this kind does not fit the module.
({PracticeTask? task, String why}) readTask(Json raw, String kind) {
  final brief = _text(raw, 'brief_md', _mostBrief);
  if (raw['fits'] == false || brief.isEmpty) {
    final why = _text(raw, 'why', _mostWhy);
    return (
      task: null,
      why: why.isEmpty ? 'This kind of task does not fit the module.' : why,
    );
  }
  final title = _text(raw, 'title', _mostTitle);
  return (
    task: (
      shown: {
        'title': title.isEmpty ? 'Practice' : title,
        'brief_md': brief,
        'criteria': _texts(
          raw['criteria'],
          _mostCriterion,
        ).take(_mostCriteria).toList(),
        'starter': kind == 'lab' ? _text(raw, 'starter', _mostStarter) : '',
      },
      files: kind == 'own_code'
          ? _texts(raw['files'], 1 << 20).take(_mostFiles).toList()
          : const [],
    ),
    why: '',
  );
}
