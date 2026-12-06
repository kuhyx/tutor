/// Stats over the cards (Anki's Card counts, Future due, Intervals and the
/// FSRS Difficulty, Stability and Retrievability graphs), from a
/// [StudyLog]'s fold and catalog.
library;

import 'package:tutor/log/fsrs6.dart';
import 'package:tutor/log/fsrs_fold.dart';
import 'package:tutor/progress/anki_stats.dart';

/// Anki's card counts; each catalog card is in exactly one.
class CardCounts {
  /// Creates the counts.
  const new({
    this.untaught = 0,
    this.learning = 0,
    this.young = 0,
    this.mature = 0,
    this.suspended = 0,
    this.flagged = 0,
  });

  /// Not taught yet (Anki's New).
  final int untaught;

  /// Taught, not reviewed since.
  final int learning;

  /// Interval under [matureDays].
  final int young;

  /// Interval of [matureDays] or more.
  final int mature;

  /// Suspended (whatever else holds).
  final int suspended;

  /// Flagged on the current rev, not suspended.
  final int flagged;

  /// Every card.
  int get total => untaught + learning + young + mature + suspended + flagged;

  /// The counts in display order.
  List<int> get all => [untaught, learning, young, mature, suspended, flagged];
}

/// [log]'s catalog cards, counted.
CardCounts cardCounts(StudyLog log) {
  final n = [0, 0, 0, 0, 0, 0];
  for (final MapEntry(:key, value: info) in log.cards.entries) {
    final card = log.fold.scheduled[key];
    final i = info.suspended
        ? 4
        : log.fold.flagged.contains(key)
        ? 5
        : card == null
        ? 0
        : log.fresh.contains(key)
        ? 1
        : intervalOf(card) < matureDays
        ? 2
        : 3;
    n[i]++;
  }
  return CardCounts(
    untaught: n[0],
    learning: n[1],
    young: n[2],
    mature: n[3],
    suspended: n[4],
    flagged: n[5],
  );
}

/// The cards the review queue can show: taught, in the catalog, neither
/// suspended nor flagged.
Map<String, FsrsCard> activeCards(StudyLog log) => {
  for (final MapEntry(:key, value: info) in log.cards.entries)
    if (log.fold.scheduled[key] case final card?
        when !info.suspended && !log.fold.flagged.contains(key))
      key: card,
};

/// Anki's Future due.
class Forecast {
  /// Creates the forecast.
  const new({required this.days, this.later = 0});

  /// Cards due per day from today (index 0 holds the overdue ones too).
  final List<int> days;

  /// Cards due after the last day shown.
  final int later;

  /// Due today, overdue included.
  int get today => days.first;

  /// Due tomorrow.
  int get tomorrow => days.length > 1 ? days[1] : 0;

  /// Every card in [days].
  int get total => days.fold(0, (a, b) => a + b);
}

/// [cards] by due day for [horizon] days after [now]'s day; a null
/// [horizon] reaches the last due card (at least a month).
Forecast forecast(Map<String, FsrsCard> cards, DateTime now, int? horizon) {
  final today = dayOf(now);
  final offsets = <int>[];
  for (final c in cards.values) {
    final o = dayOf(c.due) - today;
    offsets.add(c.due.isAfter(now) && o > 0 ? o : 0);
  }
  final last = horizon ?? offsets.fold<int>(30, (a, b) => a > b ? a : b);
  final days = List.filled(last + 1, 0);
  var later = 0;
  for (final o in offsets) {
    if (o > last) {
      later++;
    } else {
      days[o]++;
    }
  }
  return Forecast(days: days, later: later);
}

/// Anki's daily load: reviews per day the [cards] cost (sum of 1/interval).
double dailyLoad(Map<String, FsrsCard> cards) =>
    cards.values.fold(0, (a, c) => a + 1 / intervalOf(c));

/// A histogram with its bucket labels (digits only: the screen paints no
/// words) and the mean of the values.
class Histogram {
  /// Creates the histogram.
  const new({required this.labels, required this.counts, this.mean});

  /// Per bucket, e.g. `3-6`, `365+`, `40%`.
  final List<String> labels;

  /// Values per bucket.
  final List<int> counts;

  /// The mean value; null with none.
  final double? mean;

  /// Values counted.
  int get total => counts.fold(0, (a, b) => a + b);
}

/// Day buckets for intervals and stabilities: `[edges[i], edges[i+1])`.
const List<int> dayEdges = [0, 1, 2, 3, 7, 14, 21, 45, 90, 180, 365];

String _dayLabel(int i) {
  if (i == 0) return '<1';
  if (i == dayEdges.length - 1) return '${dayEdges[i]}+';
  final last = dayEdges[i + 1] - 1;
  return last == dayEdges[i] ? '$last' : '${dayEdges[i]}-$last';
}

Histogram _days(Iterable<double> values) {
  final counts = List.filled(dayEdges.length, 0);
  var sum = 0.0;
  for (final v in values) {
    sum += v;
    counts[dayEdges.lastIndexWhere((e) => v >= e)]++;
  }
  final n = counts.fold(0, (a, b) => a + b);
  return Histogram(
    labels: [for (var i = 0; i < dayEdges.length; i++) _dayLabel(i)],
    counts: counts,
    mean: n == 0 ? null : sum / n,
  );
}

Histogram _percent(Iterable<double> shares) {
  final counts = List.filled(10, 0);
  var sum = 0.0;
  for (final s in shares) {
    sum += s;
    counts[(s * 10).floor().clamp(0, 9)]++;
  }
  final n = counts.fold(0, (a, b) => a + b);
  return Histogram(
    labels: [for (var i = 0; i < 10; i++) '${i * 10}%'],
    counts: counts,
    mean: n == 0 ? null : sum / n,
  );
}

/// Anki's Card intervals (days).
Histogram intervals(Map<String, FsrsCard> cards) =>
    _days(cards.values.map((c) => intervalOf(c).toDouble()));

/// Anki's Card stability (days).
Histogram stabilities(Map<String, FsrsCard> cards) =>
    _days(cards.values.map((c) => c.stability));

/// Anki's Card difficulty, as Anki shows it: 1..10 mapped to 0..100%.
Histogram difficulties(Map<String, FsrsCard> cards) =>
    _percent(cards.values.map((c) => (c.difficulty - 1) / 9));

/// Anki's Card retrievability at [now] (`scheduler`'s FSRS-6 curve).
Histogram retrievabilities(Map<String, FsrsCard> cards, DateTime now) =>
    _percent(cards.values.map((c) => scheduler.retrievability(c, now.toUtc())));
