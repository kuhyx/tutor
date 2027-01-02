/// What each handler of a request gets.
library;

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/engine.dart';
import 'package:tutor_server/src/relay/claim.dart';
import 'package:tutor_server/src/relay/done_map.dart';
import 'package:tutor_server/src/relay/phased_session.dart';
import 'package:tutor_server/src/relay/publisher.dart';
import 'package:tutor_server/src/relay/request.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/store.dart';

/// Gives the data of the result, or throws what `failureOf` knows.
///
/// It writes neither the request nor the sessions: the server does both after
/// it returned.
typedef RequestHandler = Future<Json> Function(RequestContext context);

/// What all parts of the relay share as long as the worker runs.
class RelayParts {
  /// Of the worker [worker].
  const new({
    required this.tree,
    required this.engine,
    required this.publisher,
    required this.done,
    required this.serving,
    required this.worker,
    required this.now,
    required this.log,
  });

  /// The database.
  final Tree tree;

  /// The lessons.
  final Engine engine;

  /// Writes them to the database.
  final Publisher publisher;

  /// The finished requests.
  final DoneMap done;

  /// Has the claim that the lesson works for.
  final Serving serving;

  /// The device id of this worker.
  final String worker;

  /// The seconds since 1970.
  final double Function() now;

  /// The log of the worker.
  final RelayLog log;

  /// The session that runs; empty for none.
  String get liveId => engine.live?.talk.sessionId ?? '';
}

/// One request while it is served.
class RequestContext {
  /// Of [request], which [claim] holds.
  new(this.request, this.parts, this.claim);

  /// The request.
  final Request request;

  /// What the worker has.
  final RelayParts parts;

  /// Shows what is done now.
  final Claim claim;

  /// More sessions that the handler changed. The one that was live before, the
  /// one that is live after and the one of the request are always published.
  final Set<String> touched = {};

  /// The checked fields of the request.
  Json get body => request.body;

  /// The lessons.
  Engine get engine => parts.engine;

  double? get _sentAt => switch (request.sentAt) {
    final int ms => ms / 1000,
    null => null,
  };

  /// When the learner acted: as the database got it, or when he pressed the
  /// button shortly before.
  double get learnerTime => replyTime(request.created / 1000, _sentAt);

  /// When he gave an answer, also one that waited offline for hours.
  double get activeAt => activityTime(parts.now(), _sentAt);
}
