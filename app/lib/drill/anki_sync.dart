/// "Sync Anki & credit": asks AnkiDroid to sync (Android only, one intent
/// through a tiny MethodChannel), then polls `anki_status` until the day's
/// credited Anki minutes rise or the wait runs out.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tutor/drill/drill_models.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/util/load_steps.dart';

/// Fires AnkiDroid's `com.ichi2.anki.DO_SYNC` intent.
abstract interface class AnkiLauncher {
  /// Whether this platform can launch AnkiDroid at all.
  bool get supported;

  /// Sends the intent; false when AnkiDroid is not installed or refused.
  Future<bool> sync();
}

/// Debug seam: the screenshot build sets it so the Android-only Sync row
/// can be shown in a browser (the intent itself then reports false).
bool? debugAnkiSupported;

/// The Android implementation (`MainActivity.kt` answers `sync`).
class ChannelAnkiLauncher implements AnkiLauncher {
  /// Creates the launcher; tests pass their own [platform].
  new({this.platform});

  /// The platform check; default: Android, never the web build (a phone
  /// browser also reports `android` there, but has no channel).
  final bool Function()? platform;

  static const _channel = MethodChannel('com.kuhy.tutor/anki');

  @override
  bool get supported =>
      platform?.call() ??
      debugAnkiSupported ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  @override
  Future<bool> sync() async {
    try {
      return await _channel.invokeMethod<bool>('sync') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false; // no native side (web, desktop)
    }
  }
}

/// How the last sync run stands, for the glyph that shows it.
enum AnkiOutcome {
  /// Syncing, waiting for the credit to rise.
  syncing,

  /// The credit rose ([AnkiSync.gained] minutes).
  gained,

  /// The wait ran out with no new credit.
  none,

  /// AnkiDroid did not start a sync.
  notStarted,
}

/// One sync-and-wait run at a time.
class AnkiSync extends ChangeNotifier {
  /// Creates the sync; [interval]/[timeout]/[callTimeout]/[now] are injectable for tests.
  new({
    required RequestRelay relay,
    required this.launcher,
    this.interval = const Duration(seconds: 1),
    this.timeout = const Duration(seconds: 60),
    this.callTimeout = const Duration(seconds: 10),
    DateTime Function()? now,
  }) : _runner = RequestRunner(relay),
       _now = now ?? DateTime.now;

  /// The intent route.
  final AnkiLauncher launcher;

  /// Gap between polls.
  final Duration interval;

  /// Longest wait for the credit to rise.
  final Duration timeout;

  /// Longest wait for one `anki_status` answer (a slow PC must not hold
  /// the run past [timeout]).
  final Duration callTimeout;

  final RequestRunner _runner;
  final DateTime Function() _now;
  bool _disposed = false;

  /// Whether a run is going.
  bool running = false;

  /// How far the run is; null before the first.
  LoadTrack? track;

  /// The result line ("+3 min from Anki", or why not); null before a run.
  String? message;

  /// How the last run stands; null before a run. [message] says it in words.
  AnkiOutcome? outcome;

  /// Minutes the last run credited (with [AnkiOutcome.gained]).
  int gained = 0;

  /// Set when the PC says Claude is out.
  Unavailable? unavailable;

  /// Runs once: the baseline is asked first (so a fast sync cannot be
  /// missed) but never awaited before the intent fires; then polls.
  Future<void> run() async {
    if (running) return;
    running = true;
    final deadline = _now().add(timeout);
    final track = this.track = LoadTrack(Steps.anki);
    gained = 0;
    outcome = AnkiOutcome.syncing;
    _say('Syncing AnkiDroid...');
    final baseline = _credited();
    if (!await launcher.sync()) {
      outcome = AnkiOutcome.notStarted;
      _end('AnkiDroid did not start a sync. Is it installed?');
    } else {
      track.at(LoadStep.ankiCount);
      _end(await _wait(await baseline, deadline));
    }
  }

  // Polls until the credit passes [base]; a PC that never answered the
  // baseline sets it from the first answer instead.
  Future<String> _wait(int? base, DateTime deadline) async {
    var from = base;
    while (!_disposed && _now().isBefore(deadline)) {
      await Future<void>.delayed(interval);
      if (_disposed) break;
      final credited = await _credited();
      from ??= credited;
      if (credited != null && credited > from!) {
        gained = credited - from;
        outcome = AnkiOutcome.gained;
        return '+$gained min from Anki';
      }
    }
    outcome = AnkiOutcome.none;
    return 'No new credit from Anki yet. AnkiDroid syncs at most every 2 min.';
  }

  // One anki_status; null when the PC fails, garbles or is too slow.
  Future<int?> _credited() async {
    final RelayStatus status;
    try {
      status = await _runner.run(RequestBody.ankiStatus()).timeout(callTimeout);
    } on TimeoutException {
      return null;
    }
    if (status is! RelayDone) return null;
    try {
      final s = AnkiStatus.fromJson(status.data);
      unavailable = s.unavailable ?? unavailable;
      return s.creditedTodayMin;
    } on FormatException {
      return null;
    }
  }

  void _end(String text) {
    running = false;
    track?.done();
    _say(text);
  }

  void _say(String text) {
    message = text;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_runner.dispose());
    super.dispose();
  }
}
