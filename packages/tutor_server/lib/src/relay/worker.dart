/// The relay around one [Engine]: start, run, drain, stop.
///
/// The start never fails its host: while the database is away it tries again
/// in the background, and the page of this PC works on.
library;

import 'dart:async';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' hide RequestServer;
import 'package:tutor_server/src/carry.dart';
import 'package:tutor_server/src/engine.dart';
import 'package:tutor_server/src/leftover.dart';
import 'package:tutor_server/src/relay/background.dart';
import 'package:tutor_server/src/relay/curriculum_sync.dart';
import 'package:tutor_server/src/relay/inbox.dart';
import 'package:tutor_server/src/relay/log_wake.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/request_server.dart';
import 'package:tutor_server/src/relay/worker_beat.dart';

/// What `meta` says: the format of the tree, and the oldest app that reads it.
const treeMeta = {'schema': 1, 'min_client': 2};

/// Something that the worker does again and again.
typedef RelayJob = ({
  String name,
  Duration every,
  bool isLater,
  Future<void> Function() run,
});

/// The waits of a worker, which a test makes short.
class WorkerWaits {
  /// Those of the live worker.
  const new({
    this.retries = const [
      Duration(seconds: 5),
      Duration(seconds: 15),
      Duration(minutes: 1),
    ],
    this.refresh = const Duration(seconds: 30),
    this.drain = const Duration(seconds: 80),
    this.look = const Duration(milliseconds: 500),
  });

  /// Before each new try to start; the last one stays.
  final List<Duration> retries;

  /// Between two rounds that publish what the page of this PC changed.
  final Duration refresh;

  /// How long a request may still run when the worker stops: less than the 90 s
  /// that systemd waits.
  final Duration drain;

  /// Between two looks whether that request is done.
  final Duration look;
}

/// Every job of the relay.
class RelayWorker {
  /// Nothing touches the network before [start]. [unlockTree] opens the tree
  /// and runs at each try while it is locked, so a new password file needs no
  /// restart. [takePhone] takes in what a phone taught.
  new(
    this.parts, {
    required this.server,
    required this.curriculum,
    required this.unlockTree,
    required this.takePhone,
    this.jobs = const [],
    this.waits = const WorkerWaits(),
  });

  /// What all parts share.
  final RelayParts parts;

  /// Serves the requests.
  final RequestServer server;

  /// Keeps the subjects up to date.
  final CurriculumSync curriculum;

  /// Unlocks the tree.
  final Future<void> Function() unlockTree;

  /// Runs each minute and when a phone writes.
  final Future<void> Function() takePhone;

  /// The other work in the background, from when the relay is up.
  final List<RelayJob> jobs;

  /// How long it waits.
  final WorkerWaits waits;

  /// The requests that wait.
  late final Inbox inbox = Inbox(parts, server);

  /// Says that this worker lives.
  late final WorkerBeat beat = WorkerBeat(parts, server);
  late final _background = Background(parts.log);
  final _ready = Completer<void>();
  int _rounds = 0;

  /// Ends when the first start went well.
  Future<void> get ready => _ready.future;

  /// Begins. The pay of former days does not wait for the database.
  void start() {
    unawaited(_background.guarded('the relay', _main));
    unawaited(_background.guarded('the pay of former days', _payLeftover));
  }

  /// The leftover of every day comes first: what it pays counts for today, and
  /// what is over the limit of today goes into the carry.
  Future<void> _payLeftover() async {
    final ledger = curriculum.credit.ledger;
    final store = parts.engine.store;
    await Leftover(
      store,
      warn: parts.engine.all.warn,
    ).pay(ledger, now: parts.now());
    await spendCarry(ledger, parts.now());
  }

  Future<void> _main() async {
    for (var tries = 0; !await _startup(); tries++) {
      final last = waits.retries.length - 1;
      if (!await _background.pause(waits.retries[tries.clamp(0, last)])) return;
    }
    _listen();
    _repeat();
    curriculum.queue.start(curriculum.sync);
    _ready.complete();
  }

  /// One try to say who is there and to publish what is old.
  Future<bool> _startup() =>
      _background.guarded('the start of the relay', () async {
        if (parts.tree.client.sealer == null) await unlockTree();
        await parts.tree.put('meta', treeMeta);
        final count = await parts.publisher.startup();
        await curriculum.startup();
        // No request runs yet, so what shows `busy` is of a worker that died.
        if (parts.liveId.isNotEmpty) server.staleBusy.add(parts.liveId);
        await server.sweepBusy();
        parts.log(
          'WARNING',
          'the relay is up as worker ${parts.worker}; '
              'sessions published anew: $count',
        );
      });

  void _listen() {
    final reviews = LogWake(parts.worker, curriculum.sync, log: parts.log);
    final taught = LogWake(parts.worker, takePhone, log: parts.log);
    _background
      ..follow('requests', parts.tree.listen('requests'), inbox.take)
      ..follow('log', parts.tree.listen('log'), reviews.take)
      ..follow('phone', parts.tree.listen('phone'), taught.take);
  }

  void _repeat() {
    _background
      ..every(beatEvery, 'the beat', beat.beat)
      ..every(scanEvery, 'the scan of the requests', _scan, isLater: true)
      ..every(const Duration(minutes: 1), 'the phone take-in', takePhone)
      ..every(waits.refresh, 'the refresh', _refresh, isLater: true);
    for (final job in jobs) {
      _background.every(job.every, job.name, job.run, isLater: job.isLater);
    }
  }

  Future<void> _scan() async {
    inbox.scan();
    await inbox.collect();
  }

  /// Publishes what the relay did not cause itself, as a turn on the page.
  Future<void> _refresh() async {
    _rounds++;
    await parts.publisher.refresh();
    await server.sweepBusy();
    if (_rounds.isEven) await curriculum.sync();
    if (_rounds % 10 == 0) await parts.publisher.stats();
  }

  /// Takes no new request, lets the one that runs end, and then leaves.
  Future<void> stop() async {
    inbox.isDraining = true;
    final waited = Stopwatch()..start();
    while (!inbox.isIdle && waited.elapsed < waits.drain) {
      await Future<void>.delayed(waits.look);
    }
    curriculum.queue.stop();
    await _background.stop();
    if (_ready.isCompleted) await _leave();
    await parts.tree.close();
  }

  Future<void> _leave() async {
    try {
      await beat.leave();
    } on Object catch (error) {
      parts.log('WARNING', 'the beat stays: ${describeError(error)}');
    }
  }
}
