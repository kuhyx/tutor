/// The work on cards in the background: flagged cards are fixed, one module is
/// kept in stock, and the plans of the questions are written anew.
///
/// All of it lets a reply to the learner go first, so that his chat never waits
/// behind a draft.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' hide RequestServer;
import 'package:tutor_server/src/card_paths.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/flag_scan.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/relay/request.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/request_server.dart';
import 'package:tutor_server/src/relay/worker.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/write_ahead.dart';

/// A message that is older than this waits for no reply any more.
const _fresh = Duration(minutes: 15);

/// How long a card rests after its fix failed.
const _rest = Duration(minutes: 10);

/// Whether the newest transcript in [sessions] ends with a message of the
/// learner from just now. So a reply on the page of this PC counts too.
bool isReplyInFlight(
  Directory sessions,
  DateTime now, {
  required void Function(String) warn,
}) {
  final last = transcriptsIn(sessions).lastOrNull;
  if (last == null || now.difference(last.lastModifiedSync()) > _fresh) {
    return false;
  }
  final lines = const LineSplitter().convert(last.readAsStringSync().trim());
  if (lines.isEmpty) return false;
  try {
    final event = jsonDecode(lines.last);
    return event is Json && event['type'] == 'learner';
  } on FormatException catch (error) {
    warn('the last line of ${last.path} is unreadable: $error');
    return false;
  }
}

/// The work of one worker.
class CardWork {
  /// [fix] fixes one flagged card, [paths] writes the plans of the questions,
  /// and [sync] publishes what changed.
  new(
    this._parts,
    this._server, {
    required this.paths,
    required this.outages,
    required this.fix,
    required this.sync,
    this.look = const Duration(seconds: 1),
  });

  final RelayParts _parts;
  final RequestServer _server;

  /// The plans of the questions.
  final CardPaths paths;

  /// When Claude was away.
  final OutageLog outages;

  /// Fixes a card; it throws when the model is away.
  final Future<void> Function(Flagged flagged) fix;

  /// Brings the phone up to date.
  final Future<void> Function() sync;

  /// Between two looks whether a reply is done.
  final Duration look;

  final Map<String, Future<void>> _fixing = {};
  final Map<(String subject, String card), Stopwatch> _resting = {};
  final Set<(String subject, String module)> _failedPaths = {};

  Curriculum get _all => _parts.engine.all;
  late final _flags = FlagScan(_all);

  /// The modules whose flagged cards are fixed now.
  Map<String, Future<void>> get fixing => Map.unmodifiable(_fixing);

  /// The jobs; none if [environment] has `TUTOR_CARD_WORK=off`, as a sandbox
  /// has, whose data is a copy.
  List<RelayJob> jobs(Map<String, String> environment) =>
      environment['TUTOR_CARD_WORK'] == 'off'
      ? const []
      : [
          (
            name: 'the scan of the flags',
            every: const Duration(seconds: 5),
            isLater: true,
            run: () async => fixFlags(),
          ),
          (
            name: 'the work on the plans of the questions',
            every: const Duration(seconds: 30),
            isLater: true,
            run: writePaths,
          ),
          (
            name: 'the stock of cards',
            every: const Duration(minutes: 1),
            isLater: true,
            run: fillStock,
          ),
        ];

  /// Whether the learner waits for a reply.
  bool get isBusy =>
      _server.current[Lane.chat] != null ||
      isReplyInFlight(
        _parts.engine.store.sessions,
        DateTime.now(),
        warn: _all.warn,
      );

  /// Ends when he waits for none.
  Future<void> wait() async {
    while (isBusy) {
      await Future<void>.delayed(look);
    }
  }

  List<Flagged> _open([String? module]) {
    final held = _flags.waiting();
    return [
      for (final one in _flags.open())
        if ('${one.subject}/${one.module}' case final name
            when !held.contains(name) &&
                (module == null || module == name) &&
                !_isResting(one))
          one,
    ];
  }

  bool _isResting(Flagged one) => switch (_resting[(one.subject, one.card)]) {
    final Stopwatch since => since.elapsed < _rest,
    null => false,
  };

  /// Starts on each module that has an open flag. The cards of one module are
  /// fixed one after the other: a fix sees what the one before it added.
  void fixFlags() {
    for (final one in _open()) {
      final name = '${one.subject}/${one.module}';
      if (_fixing.containsKey(name)) continue;
      _fixing[name] = _fixModule(name).whenComplete(() => _fixing.remove(name));
    }
  }

  Future<void> _fixModule(String name) async {
    try {
      for (
        var next = _open(name).firstOrNull;
        next != null;
        next = _open(name).firstOrNull
      ) {
        await _fixCard(next);
      }
    } on Object catch (error) {
      _warn('the flags of $name are left: ${describeError(error)}');
    }
  }

  Future<void> _fixCard(Flagged flagged) async {
    try {
      await fix(flagged);
    } on Object catch (error) {
      final name = '${flagged.subject}/${flagged.module}/${flagged.card}';
      _warn('the fix of $name failed: ${describeError(error)}');
      _resting[(flagged.subject, flagged.card)] = Stopwatch()..start();
      return;
    }
    await sync();
  }

  /// Marks one module for each subject of this week, so that there are cards to
  /// read while Claude is away.
  Future<void> fillStock() async {
    final now = _parts.now();
    if (isBusy || outages.current(now) != null) return;
    final queued = keepStock(_all, (now * 1000).truncate());
    if (queued.isEmpty) return;
    _parts.log('INFO', 'cards are written ahead for $queued');
    await sync(); // this gives them to the queue
  }

  /// Writes the plans that an edit of a card made old, for one module. One that
  /// fails is not tried again by this process.
  Future<void> writePaths() async {
    if (_flags.waiting().isNotEmpty || isBusy) return;
    final next = paths
        .pending()
        .where((one) => !_failedPaths.contains(one))
        .firstOrNull;
    if (next == null) return;
    try {
      await paths.write(next.$1, next.$2);
    } on Object catch (error) {
      _warn(
        'the plans of ${next.$1}/${next.$2} failed: ${describeError(error)}',
      );
      _failedPaths.add(next);
    }
  }

  void _warn(String line) => _parts.log('WARNING', line);
}
