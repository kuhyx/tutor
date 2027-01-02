/// Repairs of the turns that a weaker model writes, a free or the local one.
///
/// In December 2026 these held each session. They turned a question into a
/// guessing game, told the answer and then asked for it, sent empty checks, and
/// passed what Claude failed; later they failed right answers for their words
/// and never ended a card (`DOCS-free-model-review-2026-12.md`,
/// `DOCS-free-model-too-strict.md`). [repairWeak] repairs what code can see;
/// the rest is the work of `weakRules`. Its pass is never the last word: the
/// card stays `unchecked` until Claude checked it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/turn.dart';

const _leadIns = {'here is a check', "here's a check"};
final _leadInEnd = RegExp(r'[.:!]+$');

String _key(Object? text) => casefold(pythonStrip(textOr(text)));

bool _isBlank(Object? found, String field) =>
    found is Json && pythonStrip(textOr(found[field])).isEmpty;

bool _isPass(Object? result) =>
    result is Json && pythonTruthOf(result['passed']);

/// A pass of a check that was closed as failed, with none passed yet.
///
/// The local model asks a failed check again in `questions`, so no check is
/// open when the right answer comes. That pass counts for the card.
bool isLatePass(Object? result, CheckState check) =>
    _isPass(result) && check.failed > 0 && check.passed == 0;

/// Repairs a weak turn in both copies, and says what was repaired.
///
/// [check] is as before the turn. An empty check goes, and so does a grade when
/// nothing was asked, an empty grade, and a check that was passed in the same
/// turn. A message that only leads in to a check that is not there shows the
/// words of the grade.
List<String> repairWeak(Json logged, Json message, CheckState check) {
  final fixed = <String>[];
  void drop(String field, String why, [String? keptAs]) {
    if (keptAs != null) logged[keptAs] = logged[field];
    logged[field] = message[field] = null;
    fixed.add(why);
  }

  if (_isBlank(logged['check'], 'question')) drop('check', 'empty check');
  final result = logged['check_result'];
  if (result != null && !check.isOpen && !isLatePass(result, check)) {
    drop('check_result', 'grade with no open check', 'check_result_dropped');
  } else if (result is Json &&
      !_isPass(result) &&
      _isBlank(result, 'feedback')) {
    drop('check_result', 'empty grade');
  }
  final posed = logged['check'];
  if (_isPass(logged['check_result']) && posed is Json) {
    final about = _key(posed['concept']);
    if (about.isEmpty || about == _key(check.concept)) {
      drop('check', 'check re-posed with its pass', 'check_dropped');
    }
  }
  if (_isOnlyLeadIn(logged) && result is Json) {
    final said = pythonStrip(textOr(result['feedback']));
    final sign = _isPass(result) ? '\u2713' : '\u274c';
    logged['message'] = message['text'] = said.isEmpty ? sign : said;
    fixed.add('check lead-in with no check');
  }
  return fixed;
}

bool _isOnlyLeadIn(Json logged) {
  if (logged['check'] != null) return false;
  final text = pythonStrip(textOr(logged['message']));
  return _leadIns.contains(casefold(text.replaceFirst(_leadInEnd, '')));
}

/// A weak [turn] that passes the check also ends the card, and asks no more.
///
/// The local model may not end a card, and the free one seldom does, so the
/// learner had to tap the button after "your answer is correct". After a tap
/// ([isTap]) nothing ends.
TutorTurn endedOnPass(
  TutorTurn turn,
  Backend backend,
  CheckState check, {
  required bool isTap,
}) {
  final result = turn.checkResult;
  if (!backend.isWeak || isTap || turn.isCardDone || !_isPass(result)) {
    return turn;
  }
  if (!check.isOpen && !isLatePass(result, check)) return turn;
  return turn.asCardEnd();
}

/// Whether a turn of [backend] may end its card. A weak one needs a check that
/// was passed on this card.
bool mayEnd(Backend backend, CheckState check) =>
    !backend.isWeak || check.passed > 0;

/// The cards of a [transcript] that had a turn of the local model.
///
/// A row of the tutor belongs to the last `start` or `next_card` before it.
Set<String> localCards(File transcript, {required void Function(String) warn}) {
  final String text;
  try {
    text = transcript.readAsStringSync();
  } on FileSystemException catch (error) {
    warn('no transcript ${transcript.path}: $error');
    return {};
  }
  var card = '';
  final found = <String>{};
  for (final line in pythonSplitLines(text)) {
    final Object? row;
    try {
      row = jsonDecode(line);
    } on FormatException {
      warn('skipping a bad line in ${transcript.path}');
      continue;
    }
    switch (row) {
      case {'type': 'start' || 'next_card', 'card': final Object named}
          when pythonTruthOf(named):
        card = pythonStrOf(named);
      case {'type': 'tutor', 'backend': 'local'} when card.isNotEmpty:
        found.add(card);
    }
  }
  return found;
}
