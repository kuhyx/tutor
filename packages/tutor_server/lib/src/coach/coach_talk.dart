/// A reply of the coach that code checked: the model is asked again until it
/// keeps to the rules.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/coach/coach.dart';
import 'package:tutor_server/src/coach/coach_program.dart';
import 'package:tutor_server/src/coach/coach_prompt.dart';
import 'package:tutor_server/src/coach/coach_state.dart';
import 'package:tutor_server/src/coach/reply_checks.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

const _tries = 3;
// The local model answers in about a second but misses the rules more often.
const _localTries = 6;
const _longestBelief = 200;
// Ends a reply of the local model that lost its question with its code.
const _plainQuestion = 'Which part of the problem should we look at first?';

/// What a reply may do: the highest rung, what he [said] and what the app adds
/// in a [note]. One that [isFree] may show the solution.
typedef ReplyRules = ({int ceiling, String said, String note, bool isFree});

/// A reply that passed; [local] is the model of this PC, if that one wrote it.
typedef CoachReply = ({
  String text,
  String rung,
  String belief,
  String? local, //
});

/// The coach, with a model that talks for it.
class CoachTalk {
  /// By the rules of [coach], in the words of [model].
  const new(this.coach, this.model, {required this.warn});

  /// The rules.
  final Coach coach;

  /// Who writes.
  final AskOrLocal model;

  /// Gets a line for the log.
  final void Function(String line) warn;

  /// What the model is told about the problem of [state].
  Future<String> rulesOf(Json state) async =>
      '${await coach.rules(state.statement)}$replyRules';

  /// Writes an [event] to the log of the coach. What fails is told only.
  Future<void> log(Json state, String event, [Json fields = const {}]) async {
    void skip(Object error) =>
        warn('coach session log skipped ($event): $error');
    try {
      await coach.log(state.textOf('slug'), event, fields);
    } on CoachError catch (error) {
      skip(error);
    } on RequestError catch (error) {
      skip(error);
    } on IOException catch (error) {
      skip(error);
    }
  }

  /// The answer to his [message]. Throws a [RequestError] when no try passes.
  Future<CoachReply> reply(Json state, String message, ReplyRules rules) async {
    final told = await rulesOf(state);
    var retry = '';
    String? local;
    for (var left = 0; left < (local == null ? _tries : _localTries); left++) {
      final Json raw;
      (raw, local) = await model(
        told,
        turnAsk(state, message, note: rules.note, retry: retry),
        replyForm,
      );
      String field(String name) => pythonStrip(pythonStrOf(raw[name] ?? ''));
      var text = field('reply_md');
      final rung = field('rung');
      retry = await _problem(state, text, rung, rules);
      if (retry.isNotEmpty && local != null) {
        final saved = await _rescued(state, text, rung, rules);
        if (saved.isNotEmpty) {
          warn('local reply rescued ($retry)');
          (text, retry) = (saved, '');
        }
      }
      if (retry.isEmpty) {
        return (
          text: text,
          rung: rung,
          belief: firstChars(field('belief'), _longestBelief),
          local: local,
        );
      }
      warn('coach reply rejected: $retry');
    }
    throw const RequestError(
      .modelError,
      'the coach gave no valid reply; try again',
      mayRetry: true,
    );
  }

  /// What is wrong with [reply]; empty for nothing.
  Future<String> _problem(
    Json state,
    String reply,
    String rung,
    ReplyRules rules,
  ) async {
    if (reply.isEmpty) return 'it was empty.';
    if (rules.isFree) return '';
    final (:mine, :names, :allowed) = _known(state, rules);
    final why =
        questionProblem(reply) ??
        rungProblem(rung, rules.ceiling) ??
        codeProblem(reply, names, allowed, state.kind);
    if (why != null) return why;
    if (state.has('code_seen')) return '';
    final leaked = await coach.leaked(reply, mine);
    return leaked.isEmpty
        ? ''
        : "it names ${leaked.join(', ')} before kuhy's first code.";
  }

  /// A refused [reply] of the local model without its code and its first
  /// questions; empty when that is no better.
  ///
  /// It copies the starter code however often it is told not to. The rest of
  /// its reply is mostly sound.
  Future<String> _rescued(
    Json state,
    String reply,
    String rung,
    ReplyRules rules,
  ) async {
    final (mine: _, :names, :allowed) = _known(state, rules);
    var text = pythonStrip(
      lastQuestionOnly(withoutCode(reply, names, allowed, state.kind)),
    );
    if (text.isNotEmpty && questionProblem(text) != null) {
      text = '$text\n\n$_plainQuestion';
    }
    return (await _problem(state, text, rung, rules)).isEmpty ? text : '';
  }

  /// What he wrote, the names in the code of the problem, and all that a reply
  /// may quote.
  ({List<String> mine, Set<String> names, String allowed}) _known(
    Json state,
    ReplyRules rules,
  ) {
    final mine = [
      for (final said in state.thread)
        if (said.has('mine')) said.textOf('md'),
      rules.said,
    ];
    return (
      mine: mine,
      names: namesIn(
        state.starterOf(state.textOf('lang')),
        state.statement,
        state.kind,
      ),
      allowed: [...mine, state.statement].join('\n'),
    );
  }
}
