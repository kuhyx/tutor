/// The request `lc_turn`: one message to the coach, with each of its rules kept
/// by code.
library;

import 'dart:math';

import 'package:focus_project/focus_project.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/coach/coach.dart';
import 'package:tutor_server/src/coach/coach_exit.dart';
import 'package:tutor_server/src/coach/coach_prompt.dart';
import 'package:tutor_server/src/coach/coach_state.dart';
import 'package:tutor_server/src/coach/gates.dart';
import 'package:tutor_server/src/coach/reply_checks.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/relay/coach_request.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

const _reveal = 'reveal';
const _writeIt = 'write it';
// How far he asks to climb.
const _hints = {'hint': 1, 'hint!': 2};
// An "ok" is no work: a message counts from this length on, or as a command.
const _leastWork = 20;

/// Serves `lc_turn`.
class CoachTurnHandler {
  /// With the rules of [coach]; a message counts for [projects].
  const new(this.coach, this.projects);

  /// The coach.
  final Coach coach;

  /// The focus projects.
  final FocusProjects projects;

  /// By the kind of the request.
  Map<String, RequestHandler> get byKind => {'lc_turn': _turn};

  Future<Json> _turn(RequestContext context) async {
    final request = CoachRequest(context, coach, projects);
    final state = request.state;
    if (state['phase'] == 'done') {
      throw const RequestError(.badRequest, 'this coach session is finished');
    }
    final text = request.body['text']! as String;
    final word = pythonStrip(text).toLowerCase();
    final isSolved = request.body['intent'] == 'solved';
    final out = await _Turn(
      request,
      state,
      text,
      word,
    ).answer(isSolved: isSolved);
    if (!out.has('held')) {
      request.save(request.id, state);
      if (isSolved ||
          word == _reveal ||
          word == _writeIt ||
          _hints.containsKey(word) ||
          lengthOf(pythonStrip(text)) >= _leastWork) {
        await request.beat();
      }
    }
    return {...out, 'state': talkView(state)};
  }
}

/// One message in a talk.
class _Turn {
  new(this.request, this.state, this.text, this.word);

  final CoachRequest request;
  final Json state;
  final String text;

  /// The message as a command.
  final String word;

  Future<Json> answer({required bool isSolved}) async {
    if (isSolved) return await explained(request.talk, state, text, request.ms);
    if (word == _reveal || _hints.containsKey(word)) return await _reply();
    if (word == _writeIt) return _letWrite();
    final (isStuck, confused) = frustration(text, state['confused']! as int);
    state['confused'] = confused;
    if (isStuck) return _offer();
    if (!state.isOpen) {
      if (labelOf(text) case final label?) return await _requirements(label);
      if (isCode(text, state.kind)) {
        return _held('[code held back: write the requirement list first]');
      }
    }
    return await _reply();
  }

  Json _held(String note) => {'held': true, 'note': note};

  Json _said(String reply) {
    state
      ..say(text, isMine: true)
      ..say(reply);
    return {'reply_md': reply};
  }

  Json _offer() {
    final rung = state.rung >= 0 ? 'H${state.rung}' : 'none';
    return {
      ..._said(
        'I have been going in circles with you: ${state.turns} turns, rung '
        '$rung. Pick one: write the whole function now and I run it, one '
        'bigger hint, or reveal.',
      ),
      'choices': wayOut,
    };
  }

  Json _letWrite() {
    state.gate
      ..['open'] = true
      ..['forced'] = true;
    if (state['phase'] == 'gate') state['phase'] = 'work';
    return _said(
      'Paste your whole function and I will run it on the examples.',
    );
  }

  /// His list of what the solution must do, under [label].
  Future<Json> _requirements(String label) async {
    final (kind, gate) = (state.kind, state.gate);
    final wanted = gateLabel[kind];
    if (label != wanted) {
      return _held('[this is a $kind problem: start with $wanted:]');
    }
    final (verdict, missing) = kind == 'sql'
        ? shapeVerdict(state.statement, text)
        : await request.coach.check(
            state.statement,
            text,
            request.context.engine.all.models.ask,
          );
    final list = pythonStrip(text);
    (state['reqs']! as List<Object?>).add(list);
    await request.talk.log(state, 'req', {'text': list});
    await request.talk.log(state, 'req_check', {
      'verdict': verdict,
      'missing': missing,
    });
    final isShort = verdict == 'incomplete';
    final tries = (gate['tries']! as int) + (isShort ? 1 : 0);
    final isForced = isShort && tries >= mostTries;
    gate
      ..['tries'] = tries
      ..['forced'] = isForced
      ..['open'] = !isShort || isForced;
    if (state.isOpen) state['phase'] = 'work';
    final names = missing.join(', ');
    final note = switch (verdict) {
      'pass' => '[requirements accepted: code is open]',
      'incomplete' when isForced =>
        '[still incomplete ($names): code accepted anyway]',
      'incomplete' =>
        '[incomplete: it does not yet say $names; $tries of $mostTries]',
      _ => '[requirements accepted (unverified): code is open]',
    };
    state
      ..say(text, isMine: true)
      ..say(note, isNote: true);
    return {'note': note};
  }

  /// Notes what the message means for the talk, before the coach answers.
  Future<void> _take({required bool isRevealed}) async {
    final talk = request.talk;
    if (isRevealed) {
      await talk.log(state, 'reveal');
      state
        ..['revealed'] = true
        ..['phase'] = 'exit'
        // The plan of the day reads it.
        ..putIfAbsent('exit_ms', () => request.ms);
    } else if (isCode(text, state.kind)) {
      if (!state.has('code_seen')) {
        await talk.log(state, 'code', {
          if (state.gate.has('forced')) 'req_incomplete': true,
        });
      }
      state
        ..['code_seen'] = true
        ..['last_code'] = text;
    }
  }

  Future<Json> _reply() async {
    final isRevealed = word == _reveal;
    await _take(isRevealed: isRevealed);
    final isOver = state.turns >= state.budget;
    final got = await request.talk.reply(state, text, (
      ceiling: highestRung(
        state.rung,
        hint: _hints[word] ?? 0,
        hasFailed: state.has('failed'),
      ),
      said: text,
      note: isRevealed
          ? revealNote
          : isOver
          ? budgetNote
          : '',
      isFree: isRevealed,
    ));
    final climbed = isRevealed ? -1 : rankOf(got.rung);
    if (climbed >= 0) {
      await request.talk.log(state, 'rung', {'rung': got.rung});
      state
        ..['failed'] = state.has('failed') && climbed <= state.rung
        ..['rung'] = max(state.rung, climbed);
    }
    if (state.textOf('belief').isEmpty) state['belief'] = got.belief;
    state['turns'] = state.turns + 1;
    return {
      ..._said(
        withShown(
          got.text,
          state.textOf('last_code'),
          state.textOf('last_table'),
        ),
      ),
      if (isOver && !isRevealed) 'banner': 'budget',
    };
  }
}
