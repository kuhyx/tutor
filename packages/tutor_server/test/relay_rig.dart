/// A whole relay for tests: a real local database and the lessons of a data
/// folder, without a model.
library;

import 'dart:io';

import 'package:crdt_sync/crdt_sync.dart';
import 'package:rtdb_relay_dart/rtdb_relay_testing.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/engine.dart';
import 'package:tutor_server/src/guard_route.dart';
import 'package:tutor_server/src/leetcode_bar.dart';
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/relay/connection.dart';
import 'package:tutor_server/src/relay/done_map.dart';
import 'package:tutor_server/src/relay/local_first.dart';
import 'package:tutor_server/src/relay/phased_session.dart';
import 'package:tutor_server/src/relay/publisher.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/request_server.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

import 'lesson_fakes.dart';
import 'random_lesson.dart';
import 'subjects.dart';

/// Argon2 that takes no time.
const weakKey = Argon2Params(memoryKiB: 64, iterations: 1, parallelism: 1);

/// Where the tutor's tree is in the database.
const treeRoot = 'tutor/v1-e2e';

/// The worker of a [RelayRig].
const rigWorker = '0f8fad5b-d9cb-469f-a165-70867728950e';

/// Its phone.
const rigPhone = '7c9e6679-7425-40de-944b-e07fc1f90ae7';

/// The [number]th request.
String requestId(int number) =>
    '01M4RBCX52MMHCK7K73E6KV9${'$number'.padLeft(2, '0')}';

class _NoGuard implements GuardRoute {
  @override
  Future<Json?> theory() async => null;

  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

/// The parts of one worker; its clock is that of [lesson].
class RelayRig {
  new _(this.live, this.tree, this.lesson, this.home, this.logged);

  /// Ends with the test that opened it.
  /// If it [isLocalFirst], its tree has a copy in this process.
  static Future<RelayRig> open({bool isLocalFirst = false}) async {
    final home = Directory.systemTemp.createTempSync('tutor_relay');
    addTearDown(() => home.deleteSync(recursive: true));
    final root = Directory('${home.path}/data')..createSync();
    inventSubjects(root);
    addFresh(root);
    final live = await LiveRtdb.start();
    addTearDown(live.close);
    final lesson = RandomLesson(
      root,
      File('${home.path}/key')..writeAsStringSync('secret'),
      writePhase(File('${home.path}/phase')),
      isFree: false,
    );
    final logged = <String>[];
    final client = live.client(tutorLayout);
    final tree = isLocalFirst
        ? LocalFirst(
            client,
            now: () => lesson.now,
            log: (level, line) => logged.add('$level $line'),
          )
        : Tree(client);
    addTearDown(tree.close);
    await unlock(tree, 'open', params: weakKey);
    live.log.clear();
    live.serverTime = (lesson.now * 1000).round();
    return RelayRig._(live, tree, lesson, home, logged);
  }

  final LiveRtdb live;
  final Tree tree;
  final RandomLesson lesson;
  final Directory home;

  /// What was logged.
  final List<String> logged;

  Engine get engine => lesson.engine;
  int get ms => (lesson.now * 1000).round();

  void log(String level, String line) => logged.add('$level $line');

  late final DoneMap done = DoneMap(
    File('${home.path}/done.jsonl'),
    lesson.now,
    log: log,
  );

  late final RelayParts parts = RelayParts(
    tree: tree,
    engine: engine,
    publisher: Publisher(
      tree,
      engine,
      done,
      bar: LeetcodeBar(engine.all, UnitCredit(lesson.ledger), _NoGuard()),
      pictureUrl: (page) async => null,
      diagrams: home,
    ),
    done: done,
    serving: Serving(),
    worker: rigWorker,
    now: () => lesson.now,
    log: log,
  );

  /// Serves with [handlers].
  RequestServer serverWith(
    Map<String, RequestHandler> handlers, {
    Future<void> Function()? sync,
    void Function()? poke,
    Future<void> Function(String)? beforeResume,
  }) => RequestServer(
    parts,
    handlers: handlers,
    sync: sync ?? () async {},
    building: OneByOne(),
    poke: poke,
    beforeResume: beforeResume,
  );

  /// A request as the phone sends it now.
  Json request(String kind, Json body, {int? sentAt}) => {
    'kind': kind,
    'dev': rigPhone,
    'created': ms,
    'sent_at': ?sentAt,
    'body': body,
  };

  /// What the database has at [path], opened.
  Future<Object?> at(String path) => tree.get(path);

  /// Waits until [isDone].
  Future<void> until(Future<bool> Function() isDone) async {
    for (var left = 500; !await isDone(); left--) {
      if (left == 0) fail('it never came; logged: $logged');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }
}
