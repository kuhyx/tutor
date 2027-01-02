/// The analysis: measure each solve, ask the model once, join the two.
///
/// Code decides what code can: the tries, the solves in one go, and which cards
/// are kept. A kept card is one whose idea such a solve used: it is never
/// changed, whatever the model says. The model names the ideas, the findings
/// and the changes.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/coach/coach_program.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/lessons.dart';
import 'package:tutor_server/src/postmortem/deck.dart';
import 'package:tutor_server/src/postmortem/evidence.dart';
import 'package:tutor_server/src/postmortem/prompt.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/store.dart';

/// What is known before the model is asked.
typedef Measured = ({
  double? theoryDone,
  List<Solve> solves,
  List<UnitCard> cards,
  List<LaterModule> later,
  String question,
});

Map<String, Json> _by(Object? rows, String key) => {
  if (rows is List<Object?>)
    for (final row in rows.whereType<Json>()) pythonStrOf(row[key]): row,
};

List<String> _strings(Object? value) => [
  if (value is List<Object?>) ...value.map(pythonStrOf),
];

List<Json> _rowsIn(Object? value) =>
    value is List<Object?> ? objectsIn(value) : const [];

/// How many of the solves before or after the theory went in one go, and how
/// many there are.
List<int> shareOf(List<Solve> solves, {required bool isAfterTheory}) {
  final mine = solves.where(
    (one) => one.isAfterTheory == isAfterTheory && one.acceptedAt != null,
  );
  return [mine.where((one) => one.isOneShot).length, mine.length];
}

List<Json> _problems(List<Solve> solves, Json answer, Set<String> ids) {
  final said = _by(answer['problems'], 'slug');
  return [
    for (final found in solves)
      if (said[found.slug] ?? const <String, Object?>{} case final model)
        {
          ...found.row,
          for (final name in const ['used', 'skipped'])
            name: [..._strings(model[name]).where(ids.contains)],
          for (final name in const ['instead', 'finding'])
            name: textOr(model[name]),
        },
  ];
}

/// Each card that a solve in one go used, with the problems; and whether only
/// solves after the theory counted (`post`) or, as there is none, all (`any`).
(Map<String, List<String>>, String) keptCards(List<Json> problems) {
  final all = problems.where((one) => one['one_shot'] == true);
  final after = all.where((one) => one['phase'] == 'post');
  final used = <String, List<String>>{};
  for (final found in after.isEmpty ? all : after) {
    for (final id in _strings(found['used'])) {
      (used[id] ??= []).add(found['slug']! as String);
    }
  }
  return (used, after.isEmpty ? 'any' : 'post');
}

List<Json> _verdicts(
  List<UnitCard> cards,
  Json answer,
  Map<String, List<String>> kept,
) {
  final said = _by(answer['cards'], 'id');
  return [
    for (final card in cards)
      _verdict(card, said[card.id] ?? const {}, kept[card.id]),
  ];
}

Json _verdict(UnitCard card, Json model, List<String>? usedBy) {
  final (front, back) = (textOr(model['front']), textOr(model['back']));
  final verdict = textOr(model['verdict']);
  final hasText = front.isNotEmpty || back.isNotEmpty;
  final change = switch (verdict) {
    _ when usedBy != null => 'kept',
    '' || 'ok' => 'same',
    'edit' when !hasText => 'same', // it would change nothing
    _ => verdict,
  };
  final isEdit = change == 'edit';
  return {
    'id': card.id,
    'module': card.module,
    'front': card.front,
    'taught': card.isTaught,
    'again': card.again,
    'change': change,
    'finding': textOr(model['finding']),
    'used_by': usedBy ?? const <String>[],
    'new_front': isEdit ? front : '',
    'new_back': isEdit ? back : '',
  };
}

/// Makes the analyses.
class Analyst {
  /// From the files of [data]; [coach] gives the text of its skill.
  const new(
    this.all, {
    required this.data,
    required this.evidence,
    required this.lessons,
    required this.coach,
  });

  /// The subjects and the models.
  final Curriculum all;

  /// The data folder of the tutor.
  final Directory data;

  /// Reads what was measured.
  final Evidence evidence;

  /// What the earlier ones taught.
  final Lessons lessons;

  /// The coach.
  final CoachProgram coach;

  Future<String> _skill() async {
    try {
      return pythonStrOf(await coach.call('skill'));
    } on Exception catch (error) {
      all.warn('post-mortem: no SKILL.md: $error');
      return '(SKILL.md unreadable: $error)';
    }
  }

  /// All that is known about [unit], without the model.
  Future<Measured> measure(FinishedUnit unit) async {
    final subject = unit.subject;
    final theoryDone = evidence.theoryDoneAt(
      File('${data.path}/module_state.json'),
      subject,
      unit.modules,
    );
    final solves = settled([
      for (final slug in unit.solves) evidence.solve(slug, theoryDone),
    ]);
    final cards = unitCards(all, subject, unit.modules);
    final later = laterModules(all, subject, unit.modules);
    return (
      theoryDone: theoryDone,
      solves: solves,
      cards: cards,
      later: later,
      question: postmortemQuestion(unit, solves, cards, (
        modules: moduleLines(all, subject, unit.modules),
        later: later,
        lessons: lessons.text(subject),
        texts: currentTexts(await _skill()),
      )),
    );
  }

  /// The analysis of [unit]; it throws what the model throws.
  Future<Json> analyse(FinishedUnit unit) async {
    final (:theoryDone, :solves, :cards, :later, :question) = await measure(
      unit,
    );
    final answer = await all.models.draft(
      postmortemRules,
      question,
      postmortemForm,
    );
    final problems = _problems(solves, answer, {
      for (final card in cards) card.id,
    });
    final (kept, basis) = keptCards(problems);
    final laterIds = {for (final one in later) one.id};
    return {
      'unit': unit.unit,
      'subject': unit.subject,
      'modules': unit.modules,
      'theory_done_at': theoryDone,
      'one_shot': {
        'post': shareOf(solves, isAfterTheory: true),
        'pre': shareOf(solves, isAfterTheory: false),
      },
      'kept_basis': basis,
      'problems': problems,
      'cards': _verdicts(cards, answer, kept),
      'new_cards': [
        for (final card in _rowsIn(answer['new_cards']))
          if (pythonTruthOf(card['front']) && pythonTruthOf(card['back']))
            {
              for (final name in const ['front', 'back', 'why'])
                name: textOr(card[name]),
              'slugs': _strings(card['slugs']),
            },
      ],
      'lessons': cleanLessons(answer['lessons'], {...kept.keys}),
      'future': [
        for (final one in _rowsIn(answer['future']))
          if (laterIds.contains(one['module'])) one,
      ],
      'skills_md': textOr(answer['skills_md']),
      'seen': [...unit.solves]..sort(compareByCodePoint),
    };
  }
}
