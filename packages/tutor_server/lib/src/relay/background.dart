/// What the relay does beside the requests: each job again and again.
library;

import 'dart:async';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';

/// Runs its jobs until [stop]. One that fails is logged and runs again.
class Background {
  /// Without jobs yet.
  new(this.log);

  /// Takes a line for each job that failed.
  final RelayLog log;

  final Set<Completer<void>> _pauses = {};
  final List<StreamSubscription<RtdbEvent>> _followed = [];
  bool _isStopped = false;

  /// Waits for [time], or until [stop]; whether the jobs go on.
  Future<bool> pause(Duration time) async {
    if (_isStopped) return false;
    final over = Completer<void>();
    final timer = Timer(time, over.complete);
    _pauses.add(over);
    await over.future;
    _pauses.remove(over);
    timer.cancel();
    return !_isStopped;
  }

  /// Does [job] each [period], which starts when the last run is over. The
  /// first is now, or after one period if [isLater].
  void every(
    Duration period,
    String name,
    Future<void> Function() job, {
    bool isLater = false,
  }) => unawaited(_repeat(period, name, job, isLater: isLater));

  Future<void> _repeat(
    Duration period,
    String name,
    Future<void> Function() job, {
    required bool isLater,
  }) async {
    if (_isStopped || (isLater && !await pause(period))) return;
    do {
      await guarded(name, job);
    } while (await pause(period));
  }

  /// Does [job] once; whether it went well.
  Future<bool> guarded(String name, Future<void> Function() job) async {
    try {
      await job();
      return true;
    } on Object catch (error) {
      if (!_isStopped) log('WARNING', '$name failed: ${describeError(error)}');
      return false;
    }
  }

  /// Gives [take] each of [events].
  void follow(
    String name,
    Stream<RtdbEvent> events,
    void Function(RtdbEvent) take,
  ) {
    if (_isStopped) return;
    _followed.add(
      events.listen((event) {
        if (event case RtdbDisconnected(:final error?)) {
          log('WARNING', '$name: the stream dropped: ${describeError(error)}');
        }
        take(event);
      }, onDone: () => log('ERROR', '$name: the database ended the stream')),
    );
  }

  /// Starts no job any more. One that runs now is not waited for: it may be in
  /// a call to the model that takes minutes.
  Future<void> stop() async {
    _isStopped = true;
    for (final pause in _pauses) {
      if (!pause.isCompleted) pause.complete();
    }
    for (final one in _followed) {
      await one.cancel();
    }
  }
}
