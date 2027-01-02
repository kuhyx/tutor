/// Asks the pick, its refusals, the due gate and advance of both versions, and
/// compares what they say.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:tutor_server/src/advance.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/learning_log.dart';
import 'package:tutor_server/src/no_card.dart';
import 'package:tutor_server/src/pick.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/retained.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_rules.dart';
import 'package:tutor_server/src/subject_store.dart';

import 'subjects.dart';
import 'twin.dart';

/// What [ask] gives, or how it refuses.
Object? _said(Object? Function() ask) {
  try {
    return ask();
  } on RequestError catch (error) {
    printOnFailure('refused: $error');
    return [error.code.word, error.message, error.extra];
  }
}

List<View> _views(SubjectStore store, Fold fold, String name, int now) {
  final plan = store.plan(name)!;
  final cards = store.cards(name);
  final title = store.needMeta(name).title;
  return [
    View(name, plan, cards, title: title),
    View(name, plan, cards, retained: holdOf(store, fold, now, subject: name)),
    View(name, plan, cards, title: title, refused: {plan.modules.first.id}),
    View(name, plan, cards, title: title, only: plan.modules.last.id),
  ];
}

Json _asked(View view, Fold fold, int now) {
  final all = [...view.cards.keys];
  final step = max(1, all.length ~/ 40);
  final ids = [for (var at = 0; at < all.length; at += step) all[at]];
  final next = _said(() => pickCard(view, fold, now));
  final skip = next is String ? next : '';
  final opened = view.plan.modules.first.id;
  return {
    'next': next,
    'skip': _said(() => pickCard(view, fold, now, skip: skip)),
    'picks': [
      for (final id in ids) _said(() => pickCard(view, fold, now, id: id)),
    ],
    'inside': [
      for (final id in ids)
        _said(() => explicitCard(view, fold, id, now, opened: opened).$1),
    ],
    'unknown': _said(() => pickCard(view, fold, now, id: 'no-such')),
    'due': dueNow(view, fold, now),
    'untaught': [
      for (final (id, module) in untaughtCards(view, fold)) [id, module.id],
    ],
    'recall': [
      for (final module in view.plan.modules) recallOf(view, module.id, fold),
    ],
  };
}

Json _answer(Directory root, List<int> times) {
  final store = SubjectStore(root, warn: printOnFailure);
  final events = LearningLog(root, warn: printOnFailure).read();
  final fold = foldEvents(events)..leaveOut(archivedSubjects(events));
  final names = store.subjects();
  final cards = {for (final name in names) name: store.cards(name)};
  return {
    'names': names,
    'all': store.subjects(withArchived: true),
    'at': [
      for (final now in times)
        {
          for (final name in names)
            if (store.plan(name)?.modules.isNotEmpty ?? false)
              name: [
                for (final view in _views(store, fold, name, now))
                  _asked(view, fold, now),
              ],
          'queue': reviewQueue(cards, finishedSubjects(store), fold, now),
        },
    ],
    'read': {
      for (final name in names)
        name: [
          store.needMeta(name).toJson(),
          store.plan(name)?.toJson(),
          {
            for (final MapEntry(key: id, value: card) in cards[name]!.entries)
              id: card.toJson(),
          },
          [
            for (final card in cards[name]!.values)
              if (card.measure() case final measure)
                {
                  'heights': measure.heights,
                  'gaps':
                      measure.height -
                      measure.heights.values.fold(0, (sum, one) => sum + one),
                  'code_ok': measure.codeOk,
                },
          ],
        ],
    },
    'advance': switch (advanceAll(store, fold)) {
      (:final changed, :final generate) => {
        'changed': changed,
        'generate': [
          for (final (subject, module) in generate) [subject, module],
        ],
      },
    },
  };
}

/// Compares both on two copies of what each of [fills] writes, in a folder of
/// its own under [folder]. Gives the Dart answers.
///
/// All cases go to one Python, as its start takes longer than a case.
Future<List<Json>> comparePicks(
  Directory folder,
  List<void Function(Directory)> fills,
  List<int> times,
) async {
  final cases = <(Directory ours, Directory theirs)>[];
  for (final (at, fill) in fills.indexed) {
    final ours = Directory('${folder.path}/$at/dart')
      ..createSync(recursive: true);
    final theirs = Directory('${folder.path}/$at/python')..createSync();
    fill(ours);
    copySubjects(ours, theirs);
    cases.add((ours, theirs));
  }
  final python =
      (await askPython('pick_twin.py', [
            for (final (_, theirs) in cases)
              {'root': theirs.path, 'times': times},
          ]))!
          as List<Object?>;
  expect(python, hasLength(cases.length));
  return [
    for (final (at, (ours, theirs)) in cases.indexed)
      _sameAs(python[at]! as Json, ours, theirs, times, 'case $at'),
  ];
}

Json _sameAs(
  Json python,
  Directory ours,
  Directory theirs,
  List<int> times,
  String name,
) {
  final dart = jsonDecode(jsonEncode(_answer(ours, times))) as Json;
  for (final MapEntry(:key, :value) in python.entries) {
    expect(dart[key], value, reason: '$name: $key');
  }
  expect(filesOf(ours), filesOf(theirs), reason: name);
  return dart;
}
