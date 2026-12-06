/// Stats over the study entries (Anki's Today, Reviews, Calendar, True
/// retention and Answer buttons), from a [StudyLog]'s entries.
library;

import 'package:tutor/model/log_event.dart';
import 'package:tutor/progress/anki_stats.dart';

/// Pass/fail counts.
class PassFail {
  /// Creates the counts.
  const new({this.passed = 0, this.failed = 0});

  /// Hard, Good or Easy.
  final int passed;

  /// Again.
  final int failed;

  /// Reviews counted.
  int get total => passed + failed;

  /// Passed share in percent, null with no review.
  int? get percent => total == 0 ? null : (100 * passed / total).round();

  /// Plus one review of [e].
  PassFail add(StudyEntry e) => e.passed
      ? PassFail(passed: passed + 1, failed: failed)
      : PassFail(passed: passed, failed: failed + 1);

  /// The sum.
  PassFail operator +(PassFail o) =>
      PassFail(passed: passed + o.passed, failed: failed + o.failed);
}

/// Anki's "Today".
class TodayStats {
  /// Creates the record.
  const new({
    this.cards = 0,
    this.learned = 0,
    this.reviews = const PassFail(),
    this.mature = const PassFail(),
    this.durMs = 0,
  });

  /// Distinct cards studied (taught or reviewed).
  final int cards;

  /// Cards taught.
  final int learned;

  /// Reviews (failed = Again).
  final PassFail reviews;

  /// Reviews of mature cards.
  final PassFail mature;

  /// Answer time of the reviews that sent one.
  final int durMs;

  /// [durMs] in whole minutes, rounded.
  int get minutes => (durMs / 60000).round();
}

/// [entries] of day [today].
TodayStats todayStats(List<StudyEntry> entries, int today) {
  final of = [
    for (final e in entries)
      if (e.day == today) e,
  ];
  var reviews = const PassFail();
  var mature = const PassFail();
  var ms = 0;
  for (final e in of.where((e) => e.isReview)) {
    reviews = reviews.add(e);
    if (e.kind == EntryKind.mature) mature = mature.add(e);
    ms += e.durMs ?? 0;
  }
  return TodayStats(
    cards: {for (final e in of) e.key}.length,
    learned: of.where((e) => !e.isReview).length,
    reviews: reviews,
    mature: mature,
    durMs: ms,
  );
}

/// One day's entries, by kind and by rating.
class DayTotals {
  /// Creates the totals.
  const new({this.kinds = const [0, 0, 0], this.grades = const [0, 0, 0, 0]});

  /// Per [EntryKind] (learn, young, mature).
  final List<int> kinds;

  /// Reviews per rating (Again..Easy).
  final List<int> grades;

  /// Every entry that day.
  int get total => kinds.fold(0, (a, b) => a + b);
}

/// Per day from [from] to [to] (inclusive), oldest first.
List<DayTotals> perDay(List<StudyEntry> entries, int from, int to) {
  final kinds = List.generate(to - from + 1, (_) => [0, 0, 0]);
  final grades = List.generate(to - from + 1, (_) => [0, 0, 0, 0]);
  for (final e in entries) {
    if (e.day < from || e.day > to) continue;
    kinds[e.day - from][e.kind.index]++;
    if (e.grade case final g?) grades[e.day - from][g.value - 1]++;
  }
  return [
    for (var i = 0; i < kinds.length; i++)
      DayTotals(kinds: kinds[i], grades: grades[i]),
  ];
}

/// Anki's footer under Reviews.
class DaysSummary {
  /// Creates the summary.
  const new({
    required this.studied,
    required this.days,
    required this.total,
    required this.durMs,
  });

  /// Days with an entry.
  final int studied;

  /// Days in the period.
  final int days;

  /// Entries in the period.
  final int total;

  /// Answer time in the period.
  final int durMs;

  /// Mean entries per studied day (0 with none).
  double get perStudiedDay => studied == 0 ? 0 : total / studied;

  /// Mean entries per day of the period.
  double get perDay => days == 0 ? 0 : total / days;
}

/// The summary of [days] (from [perDay]) and the answer time of
/// [entries] between [from] and [to].
DaysSummary summarize(
  List<DayTotals> days,
  List<StudyEntry> entries,
  int from,
  int to,
) => DaysSummary(
  studied: days.where((d) => d.total > 0).length,
  days: days.length,
  total: days.fold(0, (a, d) => a + d.total),
  durMs: entries
      .where((e) => e.day >= from && e.day <= to)
      .fold(0, (a, e) => a + (e.durMs ?? 0)),
);

/// Entries per day number (days with none absent): the calendar.
Map<int, int> activity(List<StudyEntry> entries) {
  final out = <int, int>{};
  for (final e in entries) {
    out.update(e.day, (n) => n + 1, ifAbsent: () => 1);
  }
  return out;
}

/// Study streaks in days.
class Streaks {
  /// Creates the record.
  const new({this.current = 0, this.longest = 0});

  /// Ending today, or yesterday while today is still open.
  final int current;

  /// The longest ever.
  final int longest;
}

/// The streaks of [days] ([activity]) as of [today].
Streaks streaks(Map<int, int> days, int today) {
  final sorted = days.keys.where((d) => d <= today).toList()..sort();
  var (longest, run, prev) = (0, 0, -2);
  for (final d in sorted) {
    run = d == prev + 1 ? run + 1 : 1;
    prev = d;
    if (run > longest) longest = run;
  }
  final alive = prev == today || prev == today - 1;
  return Streaks(current: alive ? run : 0, longest: longest);
}

/// The rows of Anki's True retention table.
enum RetentionSpan {
  /// Today.
  today(1, 0),

  /// Yesterday.
  yesterday(1, 1),

  /// The last 7 days.
  week(7, 0),

  /// The last 30 days.
  month(30, 0),

  /// The last 365 days.
  year(365, 0),

  /// Everything.
  all(0, 0);

  new(this.days, this.back);

  /// Days covered (0 = all).
  final int days;

  /// Days before today the span ends.
  final int back;

  /// Whether [day] is inside the span ending [today].
  bool covers(int day, int today) {
    final end = today - back;
    return day <= end && (days == 0 || day > end - days);
  }
}

/// One row: young and mature pass/fail.
typedef RetentionRow = ({PassFail young, PassFail mature});

/// Anki's True retention: per span, reviews a day or more after the last
/// step, passed = Hard/Good/Easy, by the card's interval before them.
Map<RetentionSpan, RetentionRow> trueRetention(
  List<StudyEntry> entries,
  int today,
) => {
  for (final span in RetentionSpan.values)
    span: _row(
      entries.where((e) => e.forRetention && span.covers(e.day, today)),
    ),
};

RetentionRow _row(Iterable<StudyEntry> of) {
  var young = const PassFail();
  var mature = const PassFail();
  for (final e in of) {
    if (e.kind == EntryKind.mature) {
      mature = mature.add(e);
    } else {
      young = young.add(e);
    }
  }
  return (young: young, mature: mature);
}

/// Anki's Answer buttons: per young/mature, reviews per rating (Again..Easy)
/// from day [from] on.
Map<EntryKind, List<int>> answerButtons(List<StudyEntry> entries, int from) {
  final out = {
    EntryKind.young: [0, 0, 0, 0],
    EntryKind.mature: [0, 0, 0, 0],
  };
  for (final e in entries) {
    if (e.day < from) continue;
    if (e.grade case final Grade g) out[e.kind]![g.value - 1]++;
  }
  return out;
}

/// [values] summed into at most [maxBars] groups of equal width (the last
/// may be shorter), for a chart narrower than one bar per value.
List<int> binned(List<int> values, int maxBars) {
  if (values.length <= maxBars) return values;
  final width = (values.length / maxBars).ceil();
  return [
    for (var i = 0; i < values.length; i += width)
      values.skip(i).take(width).fold(0, (a, b) => a + b),
  ];
}
