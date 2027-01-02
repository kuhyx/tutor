/// What the running post-mortem does, for the screens: `progress.json`.
///
/// It is not signed and decides nothing. A failure to write it or to notify is
/// a warning: to show the progress must never cost a post-mortem.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' show roundHalfEven;
import 'package:tutor_server/src/postmortem/evidence.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// How long one takes before any was measured, in seconds.
const double firstGuess = 660;

const _kept = 5;
const _mostError = 200;
const _counted = {'added', 'edited', 'untaught', 'suspended', 'refused'};

/// The steps of a post-mortem.
enum PostmortemStep {
  /// The model reads the evidence.
  analysing,

  /// The cards change.
  applying,

  /// The report is written.
  saving,
}

/// Shows a message on the desktop.
typedef Notify = Future<void> Function(String title, String text, {bool isBad});

/// Calls `notify-send`, but only if [environment] has `TUTOR_NOTIFY=on`: a test
/// must never reach the live screen.
Notify desktopNotify(Map<String, String> environment) =>
    (title, text, {isBad = false}) async {
      if (environment['TUTOR_NOTIFY'] != 'on') return;
      const program = '/usr/bin/notify-send';
      final options = [
        '-a',
        'tutor',
        '-u',
        if (isBad) 'critical' else 'normal',
      ];
      final done = await Process.run(program, [
        ...options,
        title,
        text,
      ]).timeout(const Duration(seconds: 10));
      if (done.exitCode != 0) {
        throw ProcessException(program, options, '${done.stderr}');
      }
    };

/// Seconds the next one should take: the median of the last [durations].
double guessFrom(List<double> durations) {
  if (durations.isEmpty) return firstGuess;
  final sorted = [...durations]..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

List<double> _durationsIn(Json data) {
  final found = [
    if (data['durations'] case final List<Object?> rows)
      for (final one in rows)
        if (one is num && one > 0) one.toDouble(),
  ];
  return _lastOf(found);
}

List<double> _lastOf(List<double> all) =>
    all.length <= _kept ? all : all.sublist(all.length - _kept);

String _clock(double at) {
  final time = DateTime.fromMillisecondsSinceEpoch((at * 1000).floor());
  String two(int number) => '$number'.padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}';
}

Map<String, int> _countsOf(Json applied) => {
  for (final MapEntry(:key, :value) in applied.entries)
    if (_counted.contains(key))
      key: switch (value) {
        final int count => count,
        final List<Object?> rows => rows.length,
        _ => 0,
      },
};

/// The one file of the progress.
class PostmortemProgress {
  /// In [file]; [notify] shows the start and the end.
  const new(this.file, {required this.notify, required this.warn});

  /// It.
  final File file;

  /// The desktop.
  final Notify notify;

  /// Gets a line for the log.
  final void Function(String) warn;

  /// What it holds; nothing when it is missing or broken.
  Json read() {
    if (!file.existsSync()) return {};
    try {
      final found = pythonJsonDecodeBytes(file.readAsBytesSync());
      return found is Json ? found : {};
    } on Exception catch (error) {
      warn('post-mortem progress unreadable, starting over: $error');
      return {};
    }
  }

  void _write(Json data) {
    try {
      file.parent.createSync(recursive: true);
      File('${file.path}.tmp')
        ..writeAsStringSync(pythonJsonEncode(data, sortKeys: true))
        ..renameSync(file.path);
    } on FileSystemException catch (error) {
      warn('post-mortem progress not written: $error');
    }
  }

  Future<void> _notify(String title, String text, {bool isBad = false}) async {
    try {
      await notify(title, text, isBad: isBad);
    } on Exception catch (error) {
      warn('post-mortem notification failed: $error');
    }
  }

  /// The post-mortem of [unit] begins at [now].
  Future<void> start(FinishedUnit unit, int revision, double now) async {
    final durations = _durationsIn(read());
    final guess = guessFrom(durations);
    _write({
      'version': 1,
      'state': 'running',
      'unit': unit.unit,
      'subject': unit.subject,
      'rev': revision,
      'stage': PostmortemStep.analysing.name,
      'started_at': now,
      'stage_at': now,
      'finished_at': null,
      'estimate_s': guess,
      'durations': durations,
      'summary': null,
      'error': null,
    });
    await _notify(
      '▶ Post-mortem ${unit.unit}',
      '${unit.solves.length} solves · ~${_clock(now + guess)} '
          '(${roundHalfEven(guess / 60)} min)',
    );
  }

  /// The running one is at [step] now.
  void stage(PostmortemStep step, double now) {
    final data = read();
    if (data['state'] != 'running') return;
    _write({...data, 'stage': step.name, 'stage_at': now});
  }

  /// The running one ended: it [applied] this, or it failed with [error].
  Future<void> finish(
    double now, {
    Json applied = const {},
    String? error,
  }) async {
    final data = read();
    if (data['state'] != 'running') return;
    final durations = _lastOf([
      ..._durationsIn(data),
      if (error == null)
        if (data['started_at'] case final num began) max(0, now - began),
    ]);
    final counts = error == null ? _countsOf(applied) : null;
    final why = error == null ? null : firstChars(error, _mostError);
    _write({
      ...data,
      'state': error == null ? 'done' : 'failed',
      'stage': null,
      'stage_at': now,
      'finished_at': now,
      'durations': durations,
      'estimate_s': guessFrom(durations),
      'summary': counts,
      'error': why,
    });
    final unit = pythonStrOf(data['unit']);
    if (why != null) {
      await _notify('✗ Post-mortem $unit', why, isBad: true);
      return;
    }
    final changes = [
      for (final MapEntry(key: name, value: count) in counts!.entries)
        if (count != 0) '$count $name',
    ].join(', ');
    await _notify(
      '✓ Post-mortem $unit',
      '${changes.isEmpty ? '0' : changes} · ⏳ Approve',
    );
  }
}
