/// One question to a model with a fixed form of answer: plans, profiles, cards.
///
/// The program is as closed off as the tutor's own ([ClaudeSetup.isolated]);
/// only the form of the answer, the model and its effort differ.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:claude_agent/claude_agent.dart';
import 'package:tutor_server/src/claude_setup.dart';
import 'package:tutor_server/src/local_model.dart';
import 'package:tutor_server/src/model_host.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/tiers.dart';

/// The form of a text.
const textForm = <String, Object?>{'type': 'string'};

/// The form of an object with exactly these [fields].
Json objectForm(Json fields) => {
  'type': 'object',
  'properties': fields,
  'required': [...fields.keys],
  'additionalProperties': false,
};

/// The form of a list of [item].
Json listForm(Json item) => {'type': 'array', 'items': item};

/// Asks a model once: the rules, the question and the form of the answer.
typedef AskModel = Future<Json> Function(String rules, String ask, Json form);

/// As [AskModel], with the name of the local model if that one answered.
typedef AskOrLocal = Future<(Json, String?)> Function(
  String rules,
  String ask,
  Json form,
);

/// The single calls of one server.
class ModelCalls {
  /// Claude as [setup] starts it, and [local] in its place.
  const new({required this.setup, required this.host, required this.local});

  /// How the program is started.
  final ClaudeSetup setup;

  /// What it shares with the other model calls.
  final ModelHost host;

  /// For when Claude cannot answer.
  final LocalModel local;

  Future<Json> _answer(String rules, String ask, Json form, Tier? tier) async {
    await host.outages.ensureReachable();
    final session = TutorSession(
      setup.call(rules, form, tier),
      host,
      patience: tier?.patience ?? turnPatience,
    );
    final Reply reply;
    try {
      reply = await session.askRaw(ask);
    } finally {
      await session.close();
    }
    final Object? found;
    try {
      // Some turns have the answer only as text.
      found = reply.structured ?? jsonDecode(reply.text);
    } on FormatException catch (error) {
      host.warn('the model call gave no JSON: ${error.message}');
      throw const RequestError(
        RequestCode.modelError,
        'the model returned no structured answer',
      );
    }
    if (found is Json) return found;
    throw const RequestError(
      RequestCode.modelError,
      "the model's answer was not an object",
    );
  }

  /// One answer in the given [form]. A failure of the model is a `model_error`;
  /// an outage is `claude_unavailable`, with the outage in it.
  Future<Json> ask(String rules, String ask, Json form, [Tier? tier]) async {
    try {
      return await _answer(rules, ask, form, tier);
    } on ClaudeUnavailable catch (error) {
      throw RequestError(
        RequestCode.claudeUnavailable,
        '$error',
        outage: error,
      );
    } on Exception catch (error) {
      if (error is! SessionError &&
          error is! ClaudeError &&
          error is! TimeoutException &&
          error is! IOException) {
        rethrow;
      }
      host.warn('curriculum model call failed: $error');
      throw RequestError(
        RequestCode.modelError,
        'the model call failed: $error',
      );
    }
  }

  Future<Json> _tiered(
    Tier tier,
    String rules,
    String prompt,
    Json form,
  ) async {
    final took = Stopwatch()..start();
    try {
      return await ask(rules, prompt, form, tier);
    } finally {
      host.warn(
        'curriculum model call (${tier.name} tier): ${tier.model} at '
        '${tier.effort}, ${took.elapsed.inSeconds} s',
      );
    }
  }

  /// [ask] on the tier that writes cards.
  Future<Json> draft(String rules, String ask, Json form) =>
      _tiered(draftTier, rules, ask, form);

  /// [ask] on the tier that writes the outline of a module.
  Future<Json> outline(String rules, String ask, Json form) =>
      _tiered(outlineTier, rules, ask, form);

  /// [ask] on the tier of all that the learner repeats.
  Future<Json> repeat(String rules, String ask, Json form) =>
      _tiered(repeatTier, rules, ask, form);

  /// [ask], or the local model while Claude is away; then its name comes too.
  ///
  /// Only for answers that code checks or that kuhy confirms before anything is
  /// kept: a weak answer must never land in a subject. No program is started
  /// while a recorded outage lasts. Without a local model the error of Claude
  /// comes as before.
  Future<(Json, String?)> askOrLocal(
    String rules,
    String prompt,
    Json form,
  ) async {
    final Exception failure;
    try {
      await host.outages.ensureAvailable();
      return (await ask(rules, prompt, form), null);
    } on ClaudeUnavailable catch (error) {
      failure = error;
    } on RequestError catch (error) {
      if (error.code != RequestCode.claudeUnavailable) rethrow;
      failure = error;
    }
    host.warn('$failure; asking the local model');
    final found = await local.ask(rules, prompt, form);
    if (found == null) throw failure;
    return (found, localModelName);
  }
}
