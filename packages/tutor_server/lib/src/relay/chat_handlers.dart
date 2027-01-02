/// The requests of a lesson, of the drill and of read mode
/// (`DOCS-contract.md` §4).
library;

import 'dart:io';

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/anki/anki_pay.dart';
import 'package:tutor_server/src/anki/collection.dart';
import 'package:tutor_server/src/card_changes.dart';
import 'package:tutor_server/src/delivery.dart';
import 'package:tutor_server/src/drill.dart';
import 'package:tutor_server/src/learn_module.dart';
import 'package:tutor_server/src/read_mode.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/relay/field_checks.dart';
import 'package:tutor_server/src/relay/model_gate.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/session_nodes.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_needs.dart';

Device _device(RequestContext context) => Device.of(context.body['device']);

Json _liveOf(RequestContext context) => {'session': context.parts.liveId};

void _needLive(RequestContext context) {
  final id = context.body['session'];
  if (context.parts.liveId != id) {
    throw RequestError(.notLive, 'session $id is not live; continue it first');
  }
}

File? _transcript(RequestContext context) {
  final file = File(
    '${context.engine.store.sessions.path}/${context.body['session']}.jsonl',
  );
  return file.existsSync() ? file : null;
}

/// The subject that he picked on Home, unless it is archived.
Future<String?> _homePick(RequestContext context) async {
  final Object? pick;
  try {
    pick = optionalSlug(await context.parts.tree.get('prefs/current_subject'));
  } on FormatException {
    return null; // as if nothing was picked
  }
  return pick is String && !context.engine.store.archived().containsKey(pick)
      ? pick
      : null;
}

/// Starts the next card of [subject]. One that waits for another subject sends
/// the start there, and so on, but never back.
Future<void> _startOrHop(
  RequestContext context,
  String? subject, {
  required bool mayResume,
}) async {
  final engine = context.engine;
  final seen = <Object?>{};
  var next = subject;
  var notices = const <Notice>[];
  while (true) {
    try {
      await engine.start(
        subject: next,
        device: _device(context),
        notices: notices,
      );
      return;
    } on RequestError catch (error) {
      final hop = elsewhere(engine.all.subjects, error);
      seen.add(error.extra['subject_id']);
      if (hop == null || seen.contains(hop.$1)) rethrow;
      next = hop.$1;
      notices = [(text: hop.$2, kind: NoticeKind.next)];
    }
    if (mayResume && await engine.continueSubject(next)) return;
  }
}

Future<Json> _start(RequestContext context) async {
  final (engine, body) = (context.engine, context.body);
  final card = body['card'] as String?;
  final isStruggling = body['struggle'] == true;
  if (isStruggling && card == null) {
    throw bad('help on a struggling card needs the card');
  }
  if (body['module'] case final String module) {
    return await startModule(
      engine,
      module,
      subject: body['subject'] as String?,
      card: card,
      device: _device(context),
    );
  }
  final subject = body['subject'] as String? ?? await _homePick(context);
  final mayResume = body['resume'] == true;
  if (card != null) {
    await engine.start(
      card: card,
      subject: subject,
      device: _device(context),
      isStruggling: isStruggling,
    );
  } else if (!mayResume || !await engine.continueSubject(subject)) {
    await _startOrHop(context, subject, mayResume: mayResume);
  }
  return _liveOf(context);
}

Future<Json> _resume(RequestContext context) async {
  final (engine, id) = (context.engine, context.body['session']);
  if (id == context.parts.liveId) return {'session': id};
  final file = _transcript(context);
  final replay = file == null
      ? null
      : SessionReplay.of(file, warn: engine.all.warn);
  if (file == null || replay == null) {
    throw bad('no session $id to continue');
  }
  if (replay.conversation.isStopped) {
    throw const RequestError(
      .notLive,
      'that session was stopped; use Repeat instead',
    );
  }
  if (replay.phone?.isTeaching ?? false) {
    throw const RequestError(
      .notLive,
      'the phone still teaches that session; end it there first',
    );
  }
  await engine.resume(file);
  return _liveOf(context);
}

Future<Json> _followUp(RequestContext context) async {
  final file = _transcript(context);
  if (file == null) {
    throw bad('no session ${context.body['session']} to reopen');
  }
  await context.engine.openFollowUp(file);
  return _liveOf(context);
}

Future<Json> _message(RequestContext context) async {
  _needLive(context);
  final request = context.request;
  await context.engine.reply(
    request.body['text']! as String,
    messageId: request.rid,
    via: Delivery(
      sentAt: switch (request.sentAt) {
        final int ms => ms / 1000,
        null => null,
      },
      receivedAt: request.created / 1000,
      device: _device(context),
    ),
  );
  final messages = context.engine.live?.talk.messages.length ?? 0;
  return {'msg': entryKey('m', messages)};
}

Future<Json> _next(RequestContext context) async {
  _needLive(context);
  await context.engine.nextCard(device: _device(context));
  return _liveOf(context);
}

Future<Json> _stop(RequestContext context) async {
  _needLive(context);
  await context.engine.stop();
  return {};
}

Future<Json> _cardDone(RequestContext context) async {
  final body = context.body;
  await context.engine.setCardDone(
    body['card']! as String,
    isDone: body['done']! as bool,
    subject: body['subject'] as String?,
  );
  return {};
}

/// Pays new Anki reviews first: the Sync button of the app.
Future<Json> _ankiStatus(RequestContext context, AnkiPay anki) async {
  try {
    return await anki.status(context.parts.now());
  } on AnkiError catch (error) {
    throw RequestError(.workerError, '$error', mayRetry: true);
  }
}

/// The handlers by kind. [drill] and [read] keep their open question as long as
/// the worker runs.
Map<String, RequestHandler> chatHandlers(
  ModelGate gate, {
  required Drill drill,
  required ReadMode read,
  required AnkiPay anki,
}) => {
  'session_start': gate.asks(_start),
  'session_resume': gate.asks(_resume),
  'message': gate.asks(_message),
  'next': gate.asks(_next),
  'stop': _stop,
  'follow_up_open': gate.asks(_followUp),
  'card_done': gate.marks(_cardDone),
  'anki_status': (context) => _ankiStatus(context, anki),
  'drill_next': (context) async =>
      drill.next(context.body['subject'] as String?, context.parts.now()),
  'drill_answer': (context) => drill.answer(
    context.body['prompt_id']! as String,
    context.body['choice']! as int,
    context.learnerTime,
  ),
  'read_next': (context) async =>
      read.next(context.body['subject'] as String?, context.parts.now()),
  'read_rate': (context) => read.rate(
    context.body['prompt_id']! as String,
    context.body['rating']! as String,
    context.learnerTime,
  ),
};
