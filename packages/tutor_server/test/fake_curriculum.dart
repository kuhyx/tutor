/// A curriculum for tests: no network, a clock that stands unless the test
/// moves it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/module_state.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/theory_phase.dart';
import 'package:tutor_server/src/wiki.dart';

/// What its clock says, in ms.
const standingTime = 1700000000000;

int _standing() => standingTime;

/// [model] for all; it says with `local` that it is the one of this PC.
CurriculumModels modelsOf(AskModel model) => CurriculumModels(
  ask: model,
  repeat: model,
  draft: model,
  outline: model,
  orLocal: (rules, ask, form) async {
    final said = await model(rules, ask, form);
    return (said, said['local'] as String?);
  },
);

/// The subjects in [root], signed with [key]; each model is [model], and the
/// network has only [pages]. Its caches are beside [root]. What the guard lets
/// be taught is in [phase]: nothing if it is null.
Curriculum fakeCurriculum(
  Directory root, {
  required File key,
  required AskModel model,
  Map<String, String> pages = const {},
  int Function() clock = _standing,
  File? phase,
}) {
  final caches = root.parent.path;
  final sources = Sources(
    Directory('$caches/sources'),
    warn: printOnFailure,
    get: (url) async => switch (pages[url]) {
      final String text => (body: utf8.encode(text), type: 'text/plain'),
      _ => throw const FetchError('gone'),
    },
  );
  return Curriculum(
    state: LearnedState(root, keyFile: key, warn: printOnFailure),
    clock: clock,
    models: modelsOf(model),
    wiki: Wiki(
      Directory('$caches/wiki'),
      sources,
      fetch: (_) async => utf8.encode('{}'),
    ),
    phase: TheoryPhase(
      file: phase ?? File(''),
      keyFile: key,
      warn: printOnFailure,
    ),
    device: 'pc',
  );
}
