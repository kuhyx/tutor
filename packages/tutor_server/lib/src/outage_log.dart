/// When Claude was unavailable: what the credit for drill and Anki looks at.
///
/// `unavailable.jsonl` holds one window on each line. Windows may overlap; a
/// reader takes them together. Lines are only added, so a crash loses none.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/python_text.dart';

/// Why Claude may be unavailable; the app has a glyph for each.
const outageReasons = {'rate_limit', 'overloaded', 'network'};

/// How long an outage without a reset time lasts, in seconds.
const int usualOutage = 15 * 60;

/// Claude was unavailable from [start] up to [end], in unix seconds.
class Outage {
  /// For [reason], one of [outageReasons].
  const new(this.start, this.end, this.reason);

  /// The first second.
  final int start;

  /// The second it was over.
  final int end;

  /// One of [outageReasons].
  final String reason;

  /// Whether it lasted at the time [at].
  bool covers(double at) => start <= at && at < end;
}

/// The outages that were recorded in one data folder.
class OutageLog {
  /// In [folder]; [warn] gets the lines that cannot be read.
  new(Directory folder, {required this.warn})
    : file = File('${folder.path}/unavailable.jsonl');

  /// The lines.
  final File file;

  /// Gets one text for each bad line.
  final void Function(String) warn;

  /// Adds the outage that starts [now] and ends at [resetsAt] if known.
  Outage record(String reason, double now, {double? resetsAt}) {
    if (!outageReasons.contains(reason)) {
      throw ArgumentError.value(reason, 'reason', 'unknown');
    }
    final start = now.truncate();
    final end = resetsAt != null && resetsAt > now
        ? resetsAt.truncate()
        : start + usualOutage;
    final line = pythonJsonEncode({
      'start': start,
      'end': end,
      'reason': reason,
    });
    file
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('$line\n', mode: FileMode.append);
    return Outage(start, end, reason);
  }

  /// Each recorded outage, oldest first.
  List<Outage> all() {
    if (!file.existsSync()) return [];
    final found = <Outage>[];
    for (final (at, line) in pythonSplitLines(
      file.readAsStringSync(),
    ).indexed) {
      final read = _read(line);
      if (read == null) {
        warn('unavailable.jsonl:${at + 1} unreadable, skipped');
      } else if (!outageReasons.contains(read.reason)) {
        warn('unavailable.jsonl:${at + 1} unknown reason, skipped');
      } else {
        // Behind those that began at the same time: the order of the file.
        final after = found.lastIndexWhere((one) => one.start <= read.start);
        found.insert(after + 1, read);
      }
    }
    return found;
  }

  /// The one that lasts [now] and ends last; null when Claude is up.
  Outage? current(double now) {
    Outage? last;
    for (final one in all()) {
      if (one.covers(now) && (last == null || one.end > last.end)) last = one;
    }
    return last;
  }
}

Outage? _read(String line) {
  final Object? read;
  try {
    read = pythonJsonDecode(line);
  } on FormatException {
    return null; // the caller says which line
  }
  if (read case {
    'start': final Object start,
    'end': final Object end,
    'reason': final reason,
  }) {
    final (from, to) = (_whole(start), _whole(end));
    if (from != null && to != null) return Outage(from, to, textOr(reason));
  }
  return null;
}

int? _whole(Object value) => switch (value) {
  final num number when number.isFinite => number.truncate(),
  final String text => int.tryParse(pythonStrip(text)),
  _ => null,
};
