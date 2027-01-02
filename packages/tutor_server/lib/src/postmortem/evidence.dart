/// What the PC measured about each solve of a finished unit.
///
/// The submissions, the active minutes and the signed row of the finish come
/// from leetcode-guard, the hints from the chats of the coach.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' show roundHalfEven;
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/store.dart';

/// The kind of a signed row that says a unit is finished.
const finishKind = 'unit_finish';

const _accepted = 'Accepted';
const int _activeGap = 5 * 60; // as the guard counts active minutes
const int _longestStart = 30 * 60;
const _mostCode = 1500;
const _mostFails = 6;
const _mostFailText = 8000;

/// Stands for a code that is not on this PC.
const noCode = '(not mirrored)';

final RegExp _slug = RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$');

/// The name of the function: two problems that are twins differ only in it.
final RegExp _entry = pythonRegExp(r'\b(function|def|fun|func)\s+\w+');

/// A finished unit and the solves it claims.
class FinishedUnit {
  const new _({
    required this.unit,
    required this.subject,
    required this.modules,
    required this.at,
    required this.solves,
  });

  /// From a signed [row]; null when its detail is malformed.
  static FinishedUnit? of(Json row) => switch (row['detail']) {
    {
      'unit': final String unit,
      'subject': final String subject,
      'at': final num at,
      'modules': final List<Object?> modules,
      'solves': final List<Object?> solves,
    }
        when unit.isNotEmpty &&
            subject.isNotEmpty &&
            [
              ...modules,
              ...solves,
            ].every((one) => one is String && _slug.hasMatch(one)) =>
      FinishedUnit._(
        unit: unit,
        subject: subject,
        modules: modules.cast(),
        at: at.toDouble(),
        solves: solves.cast(),
      ),
    _ => null,
  };

  /// Its name.
  final String unit;

  /// The subject that teaches it.
  final String subject;

  /// The modules of its theory.
  final List<String> modules;

  /// When it was finished, in seconds.
  final double at;

  /// The problems.
  final List<String> solves;
}

/// The story of one problem, as measured.
class Solve {
  /// Of the problem [slug].
  new(this.slug);

  /// Its name.
  final String slug;

  /// The first accepted submission, in seconds.
  int? acceptedAt;

  /// The submissions before it.
  int tries = 0;

  /// What each submission up to it got.
  List<String> statuses = [];

  /// The code that was accepted.
  String code = '';

  /// Each other code that failed, the newest first.
  List<String> failedCodes = [];

  /// The last code that failed.
  String failedCode = '';

  /// The active time.
  int? minutes;

  /// Whether [minutes] come from the submissions, as nothing was measured.
  bool isEstimated = false;

  /// How many hints the coach gave.
  int hints = 0;

  /// Whether the coach showed the solution.
  bool isRevealed = false;

  /// Whether it was solved after the theory.
  bool isAfterTheory = false;

  /// The earlier problem that has the same solution.
  String reuseOf = '';

  /// When each submission up to the accepted one came.
  List<int> times = [];

  /// The first chat with the coach about it.
  int? started;

  /// Solved with no miss and no help.
  bool get isOneShot =>
      acceptedAt != null &&
      tries == 0 &&
      hints == 0 &&
      !isRevealed &&
      reuseOf.isEmpty;

  /// The measured fields of the report.
  Json get row => {
    'slug': slug,
    'tries': tries,
    'minutes': minutes,
    'hints': hints,
    'revealed': isRevealed,
    'one_shot': isOneShot,
    'phase': isAfterTheory ? 'post' : 'pre',
    'ac_at': acceptedAt,
    'estimated': isEstimated,
    'reuse_of': reuseOf,
    'failed': [
      for (final one in statuses)
        if (one != _accepted) one,
    ],
  };
}

int _number(Object? value) => switch (value) {
  final num found => found.toInt(),
  true => 1,
  _ => 0,
};

int? _orNone(int number) => number == 0 ? null : number;

String _capped(Object? code) => switch (code) {
  final String text when lengthOf(text) > _mostCode =>
    '${String.fromCharCodes(text.runes.take(_mostCode))}\n[...]',
  final String text => text,
  _ => '',
};

String _bare(String code) => splitWords(code).join();

String _body(String code) =>
    _bare(code.replaceFirstMapped(_entry, (found) => found[1]!));

/// The gaps between [times] that are at most [longest], in minutes.
int _spent(List<int> times, int longest) {
  var total = 0;
  for (var at = 1; at < times.length; at++) {
    final gap = times[at] - times[at - 1];
    if (gap <= longest) total += gap;
  }
  return roundHalfEven(total / 60);
}

/// Reads the evidence.
class Evidence {
  /// From the files that [history] reads; [keyFile] checks the signed ones.
  const new(this.history, {required this.keyFile});

  /// The folders of the guard and of the coach.
  final ReworkHistory history;

  /// The key of the signatures.
  final File keyFile;

  List<Json> _submissions(String slug) {
    final read = history.read(File('${history.guard.path}/history/$slug.json'));
    final rows = [
      for (final (at, row) in objectsIn(
        read is Json ? read['submissions'] : null,
      ).indexed)
        (at, _number(row['timestamp']), row),
    ]..sort((a, b) => a.$2 == b.$2 ? a.$1 - b.$1 : a.$2 - b.$2);
    return [for (final (_, _, row) in rows) row];
  }

  /// Whether the code that solved [slug] is on this PC.
  bool hasCode(String slug) => _submissions(slug).any(
    (row) =>
        row['status'] == _accepted &&
        row['code'] is String &&
        row['code'] != '',
  );

  /// The genuine rows of [kind] in [file]; null when it cannot be read.
  List<Json>? signedRows(File file, String kind) {
    final key = readKey(keyFile, warn: history.warn);
    if (key == null) return null;
    final List<Object?> rows;
    try {
      rows = readRows(file);
    } on LedgerError catch (error) {
      history.warn('post-mortem: $error');
      return null;
    }
    final genuine = [
      for (final row in rows)
        if (row is Json && rowIsGenuine(row, key)) row,
    ];
    final left = rows.length - genuine.length;
    if (left > 0) history.warn('${file.path}: $left unverified rows ignored');
    return [
      for (final row in genuine)
        if (row['kind'] == kind) row,
    ];
  }

  /// The last genuine row of each finished unit, in the order of the file.
  List<FinishedUnit> finished() {
    final file = File('${history.guard.path}/unit_finish.json');
    final latest = <String, FinishedUnit>{};
    for (final row in signedRows(file, finishKind) ?? const <Json>[]) {
      final found = FinishedUnit.of(row);
      if (found != null) latest[found.unit] = found;
    }
    return [...latest.values];
  }

  int? _minutes(String slug, int? until) {
    final read = history.read(File('${history.guard.path}/attempts.json'));
    final beats = [
      for (final row in objectsIn(read is Json ? read['records'] : null))
        if (row['slug'] == slug)
          if (row['beats'] case final List<Object?> beats)
            for (final beat in beats)
              if (beat case [final at, _]) _number(at),
    ].where((at) => at != 0 && (until == null || at <= until)).toList()..sort();
    if (beats.isEmpty) return null;
    return _spent([
      ...beats,
      if (until != null && until >= beats.last) until,
    ], _activeGap);
  }

  static List<String> _failsOf(List<Json> before) {
    final out = <String>[];
    final seen = <String>{};
    var used = 0;
    for (final row in before.reversed) {
      final code = _capped(row['code']);
      final bare = _bare(code);
      if (bare.isEmpty || seen.contains(bare) || out.length >= _mostFails) {
        continue;
      }
      if (used + lengthOf(code) > _mostFailText) break;
      seen.add(bare);
      used += lengthOf(code);
      out.add(code);
    }
    return out;
  }

  /// [slug] as measured; [theoryDone] parts the solves before from those after.
  Solve solve(String slug, double? theoryDone) {
    final rows = _submissions(slug);
    final first = rows.indexWhere((row) => row['status'] == _accepted);
    final before = first < 0 ? rows : rows.sublist(0, first);
    final upTo = rows.take(first < 0 ? 1 : first + 1);
    final found = Solve(slug)
      ..tries = before.length
      ..statuses = [for (final row in upTo) pythonStrOf(row['status'])]
      ..times = [
        for (final row in upTo)
          if (_number(row['timestamp']) case final at when at != 0) at,
      ];
    if (first >= 0) {
      found
        ..acceptedAt = _orNone(_number(rows[first]['timestamp']))
        ..code = _capped(rows[first]['code']);
    }
    if (before.isNotEmpty) {
      found
        ..failedCode = _capped(before.last['code'])
        ..failedCodes = _failsOf(before);
    }
    final solved = found.acceptedAt;
    final starts = <int>[];
    for (final chat in history.sessionsOf(slug)) {
      if (chat['rungs'] case final List<Object?> rungs) {
        found.hints += rungs.length;
      }
      if (chat['revealed'] == true) found.isRevealed = true;
      final at = (_number(chat['created_ms']) / 1000).floor();
      if (at != 0) starts.add(at);
    }
    return found
      ..minutes = _minutes(slug, solved)
      ..started = starts.isEmpty ? null : starts.reduce((a, b) => a < b ? a : b)
      ..isAfterTheory =
          theoryDone != null &&
          theoryDone != 0 &&
          solved != null &&
          solved > theoryDone;
  }

  /// When the last of [modules] was first done; null while one is not.
  double? theoryDoneAt(File states, String subject, List<String> modules) {
    final first = <String, double>{};
    for (final row in signedRows(states, 'module_state') ?? const <Json>[]) {
      if (row['detail']
          case {
            'module': final String module,
            'at': final num at,
            'done': true,
            'subject': final of,
          }
          when of == subject && modules.contains(module)) {
        first.putIfAbsent(module, at.toDouble);
      }
    }
    if (modules.isEmpty || !modules.every(first.containsKey)) return null;
    return first.values.reduce((a, b) => a > b ? a : b);
  }
}

void _estimate(Solve found, int? previous) {
  if (found.minutes != null || found.times.isEmpty) return;
  final first = found.times.first;
  final starts = [
    for (final at in [found.started, previous])
      if (at != null && at != 0 && first >= at && first - at <= _longestStart)
        at,
  ]..sort();
  final times = [if (starts.isNotEmpty) starts.last, ...found.times]..sort();
  if (times.length < 2) return; // one time measures nothing
  final spent = _spent(times, _longestStart);
  found
    ..minutes = spent < 1 ? 1 : spent
    ..isEstimated = true;
}

/// [solves] by the time they were solved, with the missing minutes estimated
/// and each solution that was used before marked.
List<Solve> settled(List<Solve> solves) {
  final sorted = [for (final (at, one) in solves.indexed) (at, one)]
    ..sort((a, b) {
      final order = (a.$2.acceptedAt ?? 0) - (b.$2.acceptedAt ?? 0);
      return order == 0 ? a.$1 - b.$1 : order;
    });
  final bodies = <String, String>{};
  int? previous;
  for (final (_, found) in sorted) {
    _estimate(found, previous);
    previous = found.acceptedAt ?? previous;
    final body = _body(found.code);
    if (found.acceptedAt == null || body.isEmpty || found.code == noCode) {
      continue;
    }
    final earlier = bodies.putIfAbsent(body, () => found.slug);
    if (earlier != found.slug) found.reuseOf = earlier;
  }
  return [for (final (_, found) in sorted) found];
}
