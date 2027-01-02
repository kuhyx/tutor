/// One request while this worker serves it (`DOCS-contract.md` §4).
///
/// Its lease is renewed each minute, so that no other worker takes it. What the
/// turn does now goes to `busy` of its session, and what the model thinks to
/// `progress`.
library;

import 'dart:async';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:tutor_server/src/relay/live_trace.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/trace.dart';

/// So often a request may be begun.
const maxAttempts = 3;

/// What the app shows while it waits.
enum Phase {
  /// It was just taken.
  claimed('claimed'),

  /// The model writes.
  thinking('thinking'),

  /// The pictures of the turn are fetched.
  images('images'),

  /// The model looks at them.
  checkingImages('checking_images'),

  /// The result is written.
  publishing('publishing');

  new(this.word);

  /// Its name in the database.
  final String word;
}

/// A request that this worker may hold.
class Claim {
  /// Of [request], not taken yet.
  ///
  /// If it [isLocal], the page of this PC gave it to this server: no other
  /// worker can have it, so it is written without a race, which works also
  /// while the database is away.
  new(
    this._tree,
    this.request,
    this.worker,
    this._now, {
    required this.log,
    this.isLocal = false,
    this.renewEvery = kRenew,
  }) : _since = _now(),
       _lease = Lease(
         _tree.client,
         request,
         worker,
         clock: () => _momentOf(_now()),
         log: log,
       );

  final Tree _tree;
  final double Function() _now;
  final Lease _lease;

  /// The id of the request.
  final String request;

  /// The name of this worker.
  final String worker;

  /// Whether it came from the page of this PC.
  final bool isLocal;

  /// The time between two renewals.
  final Duration renewEvery;

  /// Takes a line for each write that failed.
  final RelayLog log;

  /// The session that it is about; empty for none.
  String session = '';

  /// What the learner wrote, until it is a message.
  String? text;

  /// Where the thoughts go, if anywhere.
  TracePublisher? progress;

  Phase _phase = Phase.claimed;
  double _since;
  Completer<void> _news = Completer<void>();
  bool _isStopped = false;
  Future<void>? _kept;

  /// Which try it is, from 1.
  int get attempt => isLocal ? 1 : _lease.attempt;

  /// What it does now.
  Phase get phase => _phase;

  /// The next write says that it does [value] now.
  set phase(Phase value) {
    if (value == _phase) return;
    _phase = value;
    _since = _now();
    _wake();
  }

  void _wake() {
    if (!_news.isCompleted) _news.complete();
  }

  /// Takes the request; false when another worker has it or it is gone.
  Future<bool> take() async {
    if (isLocal) {
      await _tree.put(_path, _node());
      return true;
    }
    final isTaken = await _lease.take();
    if (isTaken) _tree.saw(_path, _node());
    return isTaken;
  }

  String get _path => 'requests/$request/claim';

  Json _node() {
    final now = _momentOf(_now());
    return {
      'by': worker,
      'lease_until': now.add(kLease).millisecondsSinceEpoch,
      'attempt': attempt,
      'phase': _phase.word,
      'at': now.millisecondsSinceEpoch,
    };
  }

  /// [trace] grew.
  void showTrace(Trace trace) => progress?.update(trace);

  /// Renews the lease and writes each phase and the thoughts, until [stop].
  void keep() => _kept ??= (_keepLease(), _keepTrace()).wait;

  /// Ends [keep] once its last write is over.
  Future<void> stop() async {
    _isStopped = true;
    _wake();
    progress?.stop();
    await _kept;
  }

  /// A bug in the trace must not end the lease or the reply.
  Future<void> _keepTrace() async {
    try {
      await progress?.run();
    } on Object catch (error) {
      log('ERROR', 'live trace stopped; the reply goes on: $error');
    }
  }

  Future<void> _keepLease() async {
    await _showBusy();
    while (true) {
      await _news.future.timeout(renewEvery, onTimeout: () {});
      if (_isStopped) return;
      final isNews = _news.isCompleted;
      if (isNews) _news = Completer<void>();
      if (isLocal) {
        await _guarded(
          'the claim of $request',
          () => _tree.put(_path, _node()),
        );
      } else {
        await _lease.renew(_phase.word);
        _tree.saw(_path, _node());
      }
      if (isNews) await _showBusy();
    }
  }

  Future<void> _showBusy() async {
    if (session.isEmpty) return;
    await _guarded(
      'busy of $session',
      () => _setBusy({
        'rid': request,
        'phase': _phase.word,
        'since': _momentOf(_since).millisecondsSinceEpoch,
        'text': text,
      }),
    );
  }

  Future<void> _setBusy(Json? node) =>
      _tree.patch('sessions/$session/meta', {'busy': node});

  /// The next renewal tries again what fails here.
  Future<bool> _guarded(String what, Future<void> Function() write) async {
    try {
      await write();
      return true;
    } on RtdbError catch (error) {
      log('WARNING', '$what was not written: ${describeError(error)}');
      return false;
    }
  }

  /// Takes `busy` and `progress` away from the session; false when that failed.
  ///
  /// Always tried: a write that failed here may have landed, and a server that
  /// died may have left one.
  Future<bool> clearBusy() async {
    if (session.isEmpty) return true;
    final isCleared = await progress?.clear() ?? true;
    return await _guarded('busy of $session', () => _setBusy(null)) &&
        isCleared;
  }
}

DateTime _momentOf(double seconds) =>
    DateTime.fromMillisecondsSinceEpoch((seconds * 1000).toInt());
