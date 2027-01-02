/// The chat handlers of one lesson, without a database.
library;

import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/anki/anki_pay.dart';
import 'package:tutor_server/src/anki/collection.dart';
import 'package:tutor_server/src/claude_setup.dart';
import 'package:tutor_server/src/drill.dart';
import 'package:tutor_server/src/local_model.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/read_mode.dart';
import 'package:tutor_server/src/relay/chat_handlers.dart';
import 'package:tutor_server/src/relay/claim.dart';
import 'package:tutor_server/src/relay/done_map.dart';
import 'package:tutor_server/src/relay/model_gate.dart';
import 'package:tutor_server/src/relay/phased_session.dart';
import 'package:tutor_server/src/relay/publisher.dart';
import 'package:tutor_server/src/relay/request.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

import 'random_lesson.dart';
import 'relay_rig.dart';

class _PickTree implements Tree {
  Object? pick;

  @override
  Future<Object?> get(
    String path, {
    Map<String, String> query = const {},
  }) async => pick;

  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

class _Silent implements Publisher {
  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

class _NoClaim implements Claim {
  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

/// Serves requests to the engine of [lesson].
class ChatRig {
  /// [environment] says where the other models are.
  new(this.lesson, {Map<String, String> environment = const {}}) {
    final outages = Outages(
      OutageLog(lesson.root, warn: printOnFailure),
      now: () => lesson.now,
      warn: printOnFailure,
    );
    final where = {
      'HOME': lesson.root.path,
      'TUTOR_LOCAL_MODEL_URL': 'http://127.0.0.1:9',
      ...environment,
    };
    gate = ModelGate(
      outages,
      LocalModel(environment: where, warn: printOnFailure),
      ClaudeSetup(environment: where, sandbox: '', warn: printOnFailure),
    );
  }

  final RandomLesson lesson;
  late final ModelGate gate;
  final _tree = _PickTree();

  RelayParts get _parts => RelayParts(
    tree: _tree,
    engine: lesson.engine,
    publisher: _Silent(),
    done: DoneMap(
      File('${lesson.root.path}/done.jsonl'),
      lesson.now,
      log: (_, line) => printOnFailure(line),
    ),
    serving: Serving(),
    worker: rigWorker,
    now: () => lesson.now,
    log: (_, line) => printOnFailure(line),
  );

  /// Serves [node], with [pick] as the subject of Home.
  Future<Json> serve(Json node, {String id = '', Object? pick}) async {
    _tree.pick = pick;
    final engine = lesson.engine;
    final credit = UnitCredit(lesson.ledger);
    final handlers = chatHandlers(
      gate,
      drill: Drill(engine.store, engine.all, engine.repo, credit),
      read: ReadMode(engine.store, engine.all, credit),
      anki: AnkiPay(
        AnkiCollection(
          File('${lesson.root.path}/no_anki/collection.anki2'),
          warn: printOnFailure,
        ),
        outages: OutageLog(lesson.root, warn: printOnFailure),
        credit: credit,
      ),
    );
    final context = _contextOf(node, id.isEmpty ? requestId(1) : id);
    return await handlers[context.request.kind]!(context);
  }

  RequestContext _contextOf(Json node, String id) =>
      RequestContext(Request.of(id, node), _parts, _NoClaim());

  /// Gives [node] to a handler that [run] makes.
  Future<Json> probe(
    Json node,
    Future<Json> Function(ModelGate gate, RequestContext context) run,
  ) => run(gate, _contextOf(node, requestId(1)));
}
