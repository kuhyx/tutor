/// The modules whose cards wait to be written, which takes minutes of Claude.
library;

import 'dart:async';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/outage_retry.dart';

/// Makes one unit after the other, never while a request changes a plan.
class BuildQueue {
  /// Uses the lane [building]; [make] does the work on one unit.
  new({
    required this.building,
    required this.make,
    required this.isHidden,
    required this.log,
  });

  /// The lane that it shares with the requests.
  final OneByOne building;

  /// Writes the cards of a module, or a plan.
  final Future<void> Function(BuildUnit unit) make;

  /// Whether the subject was archived since.
  final bool Function(String subject) isHidden;

  /// Takes a line for each unit that failed.
  final RelayLog log;

  // The first is made now: it stays in here, so that nothing adds it again.
  final Set<BuildUnit> _units = {};
  final Set<BuildUnit> _failed = {};
  Future<void> Function()? _after;
  bool _isRunning = false;
  bool _isStopped = false;

  /// What waits or is made now.
  List<BuildUnit> get units => [..._units];

  /// Adds [unit], unless it waits already or failed in this process.
  void add(BuildUnit unit) {
    if (_failed.contains(unit)) return;
    _units.add(unit);
    unawaited(_drain());
  }

  /// Lets [unit] be added again after it failed.
  void forgive(BuildUnit unit) => _failed.remove(unit);

  /// From now on the units are made; [after] runs when one is done.
  void start(Future<void> Function() after) {
    _after = after;
    unawaited(_drain());
  }

  /// Makes no further unit. One that is made now goes on.
  void stop() => _isStopped = true;

  Future<void> _drain() async {
    final after = _after;
    if (after == null || _isRunning) return;
    _isRunning = true;
    while (_units.isNotEmpty && !_isStopped) {
      final unit = _units.first;
      await building.run(() => _make(unit));
      _units.remove(unit);
      await after();
    }
    _isRunning = false;
  }

  Future<void> _make(BuildUnit unit) async {
    final (subject, module) = unit;
    try {
      if (!isHidden(subject)) await make(unit);
    } on Object catch (error) {
      log(
        'WARNING',
        'generating $subject/$module failed: ${describeError(error)}',
      );
      _failed.add(unit);
    }
  }
}
