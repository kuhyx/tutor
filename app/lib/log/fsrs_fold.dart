/// The fold (curriculum §4/§5): log events -> FSRS state per card.
///
/// A pure function of the events and the catalog, identical to the Python
/// worker's (B2), checked against `contract/fsrs_vectors.json`. Fuzzing is
/// off and there are no learning steps, so every device replays the same
/// schedule from the same log.
library;

import 'package:tutor/log/fsrs6.dart';
import 'package:tutor/model/log_event.dart';

/// The scheduler both sides pin (curriculum §5); see `fsrs6.dart` for why
/// it is a port rather than the Dart `fsrs` package.
final Fsrs6 scheduler = Fsrs6();

/// A review closer than this to a kept review of the same card from a
/// different device is an offline double-tap and is dropped.
const int dedupeWindowMs = 60 * 1000;

/// `good(c)` needs the latest review at least this long after `taught`
/// (curriculum §6: real recall, not the same sitting).
const int goodGapMs = 20 * 3600 * 1000;

/// What the fold needs from a catalog card.
class CardInfo {
  /// Creates the record.
  const new({required this.rev, this.suspended = false});

  /// Current card revision (flags count only for it).
  final int rev;

  /// Suspended cards never enter the review queue.
  final bool suspended;
}

/// The fold's output.
class FoldResult {
  /// Creates the result.
  const new({
    required this.scheduled,
    required this.flagged,
    this.good = const {},
    this.reviewed = const {},
    this.struggle = const {},
    this.unchecked = const {},
  });

  /// FSRS card per taught `subject/card` key (untaught cards are absent).
  final Map<String, FsrsCard> scheduled;

  /// Keys with a flag on the card's current rev.
  final Set<String> flagged;

  /// Keys whose card is `good` (curriculum §6): taught, and the latest
  /// review since then rated Good or Easy 20 h or more after `taught`.
  final Set<String> good;

  /// Keys whose card is `reviewed` (the module unlock): taught, and at
  /// least one app review (never a PC drill pick, [isDrill]) since the
  /// latest `taught` rated Good or Easy, with no time gap. Sticky: a later
  /// Again does not clear it; only a new `taught` or an `untaught` does.
  final Set<String> reviewed;

  /// Fold step 7 (`DOCS-contract-struggle.md` §3): per taught key, the
  /// trailing run of Again among the kept reviews at the card's current rev
  /// since the latest `taught`; absent = 0.
  final Map<String, int> struggle;

  /// Fold step 11: taught keys marked `unchecked` (taught without Claude)
  /// that no `checked`, re-teach or `untaught` has cleared yet.
  final Set<String> unchecked;

  /// [struggle] of [key] (0 when absent).
  int struggleOf(String key) => struggle[key] ?? 0;
}

/// One entry of the review queue.
class DueCard {
  /// Creates the entry.
  const new(this.key, this.due);

  /// `subject/card`.
  final String key;

  /// When it fell due.
  final DateTime due;
}

DateTime _utc(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

/// Merges every device's events, sorted by `(at, eid)`, minus double taps
/// and minus every review a `review_undo` names (and the undos): an undone
/// review is ignored entirely, also by the double-tap check.
List<LoggedEvent> mergeEvents(Iterable<LoggedEvent> events) {
  final all = events.toList();
  final undone = {
    for (final e in all)
      if (e.event case ReviewUndoEvent(:final of)) of,
  };
  final sorted =
      [
        for (final e in all)
          if (e.event is! ReviewUndoEvent &&
              !(e.event is ReviewEvent && undone.contains(e.eid)))
            e,
      ]..sort((a, b) {
        final byAt = a.event.at.compareTo(b.event.at);
        return byAt != 0 ? byAt : a.eid.compareTo(b.eid);
      });
  final kept = <LoggedEvent>[];
  final reviews = <String, List<LoggedEvent>>{};
  // A review of an untaught card is ignored by the fold and never counts
  // for the dedupe either (curriculum §4.3).
  final taught = <String>{};
  for (final e in sorted) {
    final event = e.event;
    if (event is TaughtEvent) taught.add(event.key);
    if (event is UntaughtEvent) taught.remove(event.key);
    if (event is ReviewEvent && taught.contains(event.key)) {
      final prior = reviews.putIfAbsent(event.key, () => []);
      final doubleTap = prior.any(
        (p) => p.dev != e.dev && event.at - p.event.at < dedupeWindowMs,
      );
      if (doubleTap) continue;
      prior.add(e);
    }
    kept.add(e);
  }
  return kept;
}

/// Devices that wrote a `taught`/`untaught`: the PC worker(s), whose only
/// reviews are drill picks (older ones carry no `src`).
Set<String> workerDevices(Iterable<LoggedEvent> events) => {
  for (final e in events)
    if (e.event is TaughtEvent || e.event is UntaughtEvent) e.dev,
};

/// A drill pick (curriculum §6): `src: "drill"`, or a review by a worker.
bool isDrill(LoggedEvent e, Set<String> workers) {
  final event = e.event;
  return event is ReviewEvent && (event.isDrill || workers.contains(e.dev));
}

/// One FSRS step the fold applied: a `taught` ([before] null: a new card)
/// or a kept review of a taught card ([before] its state just before).
class FoldStep {
  /// Creates the step.
  const new(this.event, this.before, this.after);

  /// The `taught` or `review` event.
  final LoggedEvent event;

  /// The card before a review; null for a `taught`.
  final FsrsCard? before;

  /// The card after the step.
  final FsrsCard after;
}

/// Folds [events] against [cards] (keyed `subject/card`); [onStep] hears
/// every FSRS step in fold order (Stats replays reviews through it, so its
/// numbers can never drift from the schedule).
FoldResult fold(
  Iterable<LoggedEvent> events,
  Map<String, CardInfo> cards, {
  void Function(FoldStep step)? onStep,
}) {
  final scheduled = <String, FsrsCard>{};
  final flagged = <String>{};
  final taughtAt = <String, int>{};
  final latest = <String, ReviewEvent>{};
  final reviewed = <String>{};
  final struggle = <String, int>{};
  final unchecked = <String>{};
  final all = events.toList();
  // The whole log first, so event order cannot change who is a worker.
  final workers = workerDevices(all);
  for (final e in mergeEvents(all)) {
    final event = e.event;
    final key = event.key;
    switch (event) {
      case TaughtEvent(:final at):
        // Taught (or re-taught): a new FSRS card reviewed Good at `at`.
        final card = scheduled[key] = scheduler.first(Grade.good, _utc(at));
        onStep?.call(FoldStep(e, null, card));
        taughtAt[key] = at;
        latest.remove(key);
        reviewed.remove(key);
        struggle.remove(key);
        unchecked.remove(key);
      case UntaughtEvent():
        scheduled.remove(key);
        taughtAt.remove(key);
        latest.remove(key);
        reviewed.remove(key);
        struggle.remove(key);
        unchecked.remove(key);
      case CheckMarkEvent(unchecked: final on):
        if (on && scheduled.containsKey(key)) {
          unchecked.add(key);
        } else {
          unchecked.remove(key);
        }
      case ReviewEvent(:final at, :final grade):
        final card = scheduled[key];
        if (card == null) continue; // a review of an untaught card
        final next = scheduled[key] = scheduler.review(card, grade, _utc(at));
        onStep?.call(FoldStep(e, card, next));
        latest[key] = event;
        // A drill pick schedules, but only an app rating marks `reviewed`.
        if (grade.value >= Grade.good.value && !isDrill(e, workers)) {
          reviewed.add(key);
        }
        // Step 7: only the current wording's ratings; Again extends the run,
        // anything else ends it (an old-rev review does neither).
        if (event.rev != cards[key]?.rev) continue;
        if (grade == Grade.again) {
          struggle.update(key, (n) => n + 1, ifAbsent: () => 1);
        } else {
          struggle.remove(key);
        }
      case FlagEvent(:final rev):
        if (cards[key]?.rev == rev) flagged.add(key);
      case ReviewUndoEvent():
        break; // applied in mergeEvents
      case NewCapEvent():
        break; // the old daily cap's setting: ignored
    }
  }
  return FoldResult(
    scheduled: scheduled,
    flagged: flagged,
    good: {
      for (final MapEntry(:key, value: r) in latest.entries)
        if (r.grade.value >= Grade.good.value &&
            r.at >= taughtAt[key]! + goodGapMs)
          key,
    },
    reviewed: reviewed,
    struggle: struggle,
    unchecked: unchecked,
  );
}

/// Due cards from every subject: taught, `due <= now`, not flagged, not
/// suspended, in the catalog; no cap. The [retained] subjects' cards (the
/// finished ones, `retainedSubjects`) come first; each part oldest due
/// first, then by key (`contract/retained_queue_vectors.json`, the worker's
/// `retained.queue`).
List<DueCard> reviewQueue(
  FoldResult result,
  Map<String, CardInfo> cards,
  DateTime now, {
  Set<String> retained = const {},
}) {
  bool kept(DueCard d) => retained.contains(subjectOf(d.key));
  final due =
      <DueCard>[
        for (final entry in result.scheduled.entries)
          if (!entry.value.due.isAfter(now) &&
              !result.flagged.contains(entry.key) &&
              !(cards[entry.key]?.suspended ?? true))
            DueCard(entry.key, entry.value.due),
      ]..sort((a, b) {
        if (kept(a) != kept(b)) return kept(a) ? -1 : 1;
        final byDue = a.due.compareTo(b.due);
        return byDue != 0 ? byDue : a.key.compareTo(b.key);
      });
  return due;
}

/// The subject id of a `subject/card` key.
String subjectOf(String key) => key.substring(0, key.indexOf('/'));

/// Subject id -> how many of [queue] are its (subjects with none absent).
Map<String, int> dueBySubject(List<DueCard> queue) {
  final out = <String, int>{};
  for (final d in queue) {
    out.update(d.key.split('/').first, (n) => n + 1, ifAbsent: () => 1);
  }
  return out;
}
