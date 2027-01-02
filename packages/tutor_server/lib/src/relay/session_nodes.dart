/// A session as the relay publishes it, made from its transcript alone
/// (`DOCS-contract.md` §6).
///
/// Its `rev` is the number of events of the transcript: it only grows, so it
/// tells an old copy in the database from the one of now.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' show isSessionId;
import 'package:tutor_server/src/clock.dart';
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/relay/media_out.dart';
import 'package:tutor_server/src/session_history.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/shader.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

const _tutorKeys = [
  'text',
  'questions',
  'choices',
  'low_effort',
  'check',
  'check_result',
];

/// Published only when they say something.
const _tutorFlags = [
  'mastered_new',
  'card_done',
  'notices',
  'notice_kinds',
  'trace',
  'by', // of the phone
  'figure',
];

/// [seconds] in whole ms, as the database holds each time.
int msOf(double seconds) => (seconds * 1000).toInt();

/// The key of the [number]th entry: `m0001`. Bare numbers would become a list.
String entryKey(String letter, int number) =>
    '$letter${'$number'.padLeft(4, '0')}';

/// What the nodes of a session need besides its transcript.
class NodeSources {
  /// As it is at [now].
  const new({
    required this.history,
    required this.now,
    required this.deviceOf,
    required this.pictureUrl,
    required this.diagrams,
    required this.warn,
    this.bar,
  });

  /// The decks and the other sessions.
  final HistoryView history;

  /// The time, in seconds.
  final double now;

  /// The device that sent a request.
  final String? Function(String request) deviceOf;

  /// The small picture of a page of Commons.
  final Future<String?> Function(String page) pictureUrl;

  /// The folder of the drawings.
  final Directory diagrams;

  /// Gets what cannot be read.
  final void Function(String) warn;

  /// The LeetCode bar of a card, if it has one.
  final Future<Json?> Function(String subject, String card)? bar;
}

/// The events of session [id]; null when there is no such session.
List<Json>? _eventsOf(
  Store store,
  String id, {
  required void Function(String) warn,
}) {
  final file = store.transcript(id);
  if (!isSessionId(id) || !file.existsSync()) return null;
  return readTranscript(file, warn: warn);
}

/// How many events the transcript of [id] has; 0 for none.
int transcriptRev(
  Store store,
  String id, {
  required void Function(String) warn,
}) => _eventsOf(store, id, warn: warn)?.length ?? 0;

/// What the database holds of one session.
class SessionNodes {
  const new _({
    required this.rev,
    required this.meta,
    required this.messages,
    required this.receipts,
    required this.row,
  });

  /// The number of events that it was made of.
  final int rev;

  /// `meta`.
  final Json meta;

  /// `msgs`.
  final Json messages;

  /// `receipts`.
  final Json receipts;

  /// Its row in `session_index`.
  final Json row;

  /// Of session [id] of [store]; null when it does not exist or is empty.
  static Future<SessionNodes?> of(
    Store store,
    String id,
    NodeSources sources,
  ) async {
    final events = _eventsOf(store, id, warn: sources.warn);
    if (events == null) return null;
    final talk = SessionReplay.of(
      store.transcript(id),
      warn: sources.warn,
    )?.conversation;
    if (talk == null) return null;
    final start = events.firstWhere((one) => one['type'] == 'start');
    final said = textOr(start['subject']);
    final subject = said.isEmpty ? defaultSubject : said;
    final messages = await messageNodes(talk, events, sources);
    final rev = events.length;
    final meta = _meta(talk, messages, sources, subject: subject, rev: rev);
    // History has no bar: it would outlive the phase that it was for.
    final bar = sources.history.live == id && !talk.isStopped
        ? await sources.bar?.call(subject, talk.cardId)
        : null;
    return SessionNodes._(
      rev: rev,
      meta: {...meta, 'leetcode': ?bar},
      messages: _keyed('m', messages),
      receipts: _keyed('r', talk.receipts),
      row: _row(sources.history.listed(talk), subject: subject, rev: rev),
    );
  }
}

Json _keyed(String letter, List<Json> entries) => {
  for (final (at, one) in entries.indexed) entryKey(letter, at + 1): one,
};

/// The times of the tutor's messages, and the id and time of each message of
/// the learner that got an answer: the replay keeps no other.
(List<int>, List<(String, int)>) _times(List<Json> events) {
  final tutor = <int>[];
  final learner = <(String, int)>[];
  Json? waiting;
  for (final event in events) {
    switch (event['type']) {
      case 'learner':
        waiting = event;
      case 'tutor':
        if (waiting != null) {
          learner.add((textOr(waiting['msg_id']), msOf(eventTime(waiting))));
        }
        tutor.add(msOf(eventTime(event)));
        waiting = null;
      case 'next_card' || 'stop':
        waiting = null;
    }
  }
  return (tutor, learner);
}

/// The messages of [talk], each with its time from [events].
Future<List<Json>> messageNodes(
  Conversation talk,
  List<Json> events,
  NodeSources sources,
) async {
  final (tutor, learner) = _times(events);
  final tutorAt = tutor.iterator;
  final learnerAt = learner.iterator;
  return [
    for (final raw in talk.messages)
      switch (raw['role']) {
        'tutor' => await _tutorNode(
          raw,
          tutorAt.moveNext() ? tutorAt.current : null,
          sources,
        ),
        'learner' => _learnerNode(
          raw,
          learnerAt.moveNext() ? learnerAt.current : ('', null),
          sources,
        ),
        _ => {
          for (final key in const ['role', 'text', 'card_id']) key: raw[key],
        },
      },
  ];
}

Json _learnerNode(Json raw, (String, int?) sent, NodeSources sources) {
  final (request, at) = sent;
  return {
    'role': 'learner',
    'text': raw.containsKey('text') ? raw['text'] : '',
    'at': at,
    if (request.isNotEmpty) ...{
      'rid': request,
      'dev': sources.deviceOf(request),
    },
  };
}

Future<Json> _tutorNode(Json raw, int? at, NodeSources sources) async {
  final pictures = raw['images'];
  return {
    'role': 'tutor',
    for (final key in _tutorKeys) key: raw[key],
    'images': [
      for (final one in pictures is List ? pictures : const <Object?>[])
        await pictureNode(one! as Json, sources.pictureUrl),
    ],
    'diagrams': diagramNodes(raw, sources.diagrams, warn: sources.warn),
    'shader': ?cleanShader(raw['shader'], warn: sources.warn),
    for (final key in _tutorFlags)
      if (pythonTruthOf(raw[key])) key: raw[key],
    'at': at,
  };
}

/// The start in the [id] of a session, which is in local time, in ms.
int startedAt(String id) {
  int part(int from, int to) => int.parse(id.substring(from, to));
  return DateTime(
    part(0, 4),
    part(4, 6),
    part(6, 8),
    part(9, 11),
    part(11, 13),
    part(13, 15),
  ).millisecondsSinceEpoch;
}

Json _meta(
  Conversation talk,
  List<Json> messages,
  NodeSources sources, {
  required String subject,
  required int rev,
}) {
  final clock = talk.clock.snapshot(sources.now);
  final last = messages.lastOrNull;
  final isWaiting = !talk.isStopped && last?['role'] == 'tutor';
  return {
    'subject': subject,
    'card': {
      'id': talk.cardId,
      'front': sources.history.fronts[talk.cardId] ?? talk.cardId,
    },
    'started': startedAt(talk.sessionId),
    'stopped': talk.isStopped,
    'card_done': talk.isCardDone,
    'check_open': talk.check.isOpen,
    'n': messages.length,
    'rev': rev,
    'clock': {
      'active_seconds': clock['active_seconds'],
      'paused_reason': clock['paused_reason'],
      'awaiting_since': isWaiting ? last!['at'] : null,
      'reply_timeout_s': replyTimeout.toInt(),
    },
    'credited_minutes': receiptMinutes(talk.receipts),
    'busy': null,
  };
}

Json _row(Json listed, {required String subject, required int rev}) {
  final id = listed['session_id']! as String;
  String part(int from, int to) => id.substring(from, to);
  return {
    'started':
        '${part(0, 4)}-${part(4, 6)}-${part(6, 8)} '
        '${part(9, 11)}:${part(11, 13)}',
    'subject': subject,
    'cards': listed['cards'],
    'active_minutes': (listed['active_seconds']! as double) ~/ 60,
    'credited_minutes': listed['credited_minutes'],
    'stopped': listed['stopped'],
    'auto_archived': listed['auto_archived'],
    'rev': rev,
  };
}
