/// Anki-style statistics (the Stats screen), computed on this device from
/// the event log and the cached catalog. Nothing is stored: the log is
/// replayed through the fold's [FoldStep] hook, so every interval, elapsed
/// day and memory state is exactly the one the review queue schedules with
/// (one FSRS implementation, `fsrs6.dart`; one set of fold rules: undone
/// reviews, double taps and reviews of untaught cards never count).
///
/// Mapping onto Anki (no learning steps here, curriculum §5): a `taught`
/// is the new card's first answer (Anki's "Learning" entry); a later review
/// is young or mature by the interval the card had before it (Anki's
/// `lastIvl`, mature at 21 days). A taught card not reviewed since is a
/// "learning" card in the card counts. Days are local calendar days.
/// Drill picks schedule like any review, so they count too.
library;

import 'package:tutor/log/fsrs6.dart';
import 'package:tutor/log/fsrs_fold.dart';
import 'package:tutor/model/log_event.dart';

export 'package:tutor/progress/stats_cards.dart';
export 'package:tutor/progress/stats_history.dart';

/// Anki's young/mature line: an interval this long or longer is mature.
const int matureDays = 21;

/// What a study entry was.
enum EntryKind {
  /// A `taught`: a new card learned (Anki's Learning entry).
  learn,

  /// A review of a card whose interval was under [matureDays].
  young,

  /// A review of a card whose interval was [matureDays] or more.
  mature,
}

/// The local calendar day of [t] as a day number (DST-proof).
int dayOf(DateTime t) {
  final l = t.toLocal();
  return DateTime.utc(l.year, l.month, l.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
}

/// The local date of day number [day].
DateTime dateOfDay(int day) {
  final u = DateTime.fromMillisecondsSinceEpoch(
    day * Duration.millisecondsPerDay,
    isUtc: true,
  );
  return DateTime(u.year, u.month, u.day);
}

/// Whole days from [card]'s last review to its due (its interval).
int intervalOf(FsrsCard card) => card.due.difference(card.lastReview).inDays;

/// The subject of a `subject/card` key.
String subjectOf(String key) => key.substring(0, key.indexOf('/'));

/// One study entry: a `taught` ([grade] null) or a kept review.
class StudyEntry {
  /// Creates the entry.
  const new({
    required this.key,
    required this.day,
    required this.kind,
    this.grade,
    this.durMs,
    this.elapsedDays = 0,
    this.lastInterval = 0,
  });

  /// `subject/card`.
  final String key;

  /// Local day number ([dayOf]).
  final int day;

  /// Learn, young or mature.
  final EntryKind kind;

  /// The rating; null for a `taught`.
  final Grade? grade;

  /// Answer time (reviews that sent one).
  final int? durMs;

  /// Whole days since the card's previous step (FSRS's elapsed days).
  final int elapsedDays;

  /// The interval the card had before this review (Anki's `lastIvl`).
  final int lastInterval;

  /// A rating (not a `taught`).
  bool get isReview => grade != null;

  /// Rated Hard, Good or Easy.
  bool get passed => isReview && grade != Grade.again;

  /// Counts for true retention: a review a day or more after the last
  /// step (Anki leaves same-day learning steps out the same way).
  bool get forRetention => isReview && elapsedDays >= 1;
}

/// The replayed log.
class StudyLog {
  /// Creates the record.
  const new({
    required this.entries,
    required this.fold,
    required this.cards,
    this.fresh = const {},
  });

  /// Every entry, in fold order.
  final List<StudyEntry> entries;

  /// The fold's result.
  final FoldResult fold;

  /// The catalog (suspended, rev) the fold ran against.
  final Map<String, CardInfo> cards;

  /// Taught keys not reviewed since their latest `taught`.
  final Set<String> fresh;

  /// Only [subject]'s entries and cards; null keeps everything.
  StudyLog only(String? subject) {
    if (subject == null) return this;
    bool mine(String key) => subjectOf(key) == subject;
    return StudyLog(
      entries: [
        for (final e in entries)
          if (mine(e.key)) e,
      ],
      fold: fold,
      cards: {
        for (final MapEntry(:key, :value) in cards.entries)
          if (mine(key)) key: value,
      },
      fresh: fresh.where(mine).toSet(),
    );
  }

  /// The first day with an entry (fold order is time order), or null.
  int? get firstDay => entries.firstOrNull?.day;
}

/// Replays [events] against [cards] (keyed `subject/card`).
StudyLog replay(Iterable<LoggedEvent> events, Map<String, CardInfo> cards) {
  final entries = <StudyEntry>[];
  final fresh = <String>{};
  final result = fold(
    events,
    cards,
    onStep: (step) {
      final key = step.event.event.key;
      final day = dayOf(step.after.lastReview);
      final before = step.before;
      final event = step.event.event;
      if (before == null || event is! ReviewEvent) {
        fresh.add(key);
        entries.add(StudyEntry(key: key, day: day, kind: EntryKind.learn));
        return;
      }
      fresh.remove(key);
      final last = intervalOf(before);
      entries.add(
        StudyEntry(
          key: key,
          day: day,
          kind: last >= matureDays ? EntryKind.mature : EntryKind.young,
          grade: event.grade,
          durMs: event.durMs,
          elapsedDays: step.after.lastReview
              .difference(before.lastReview)
              .inDays,
          lastInterval: last,
        ),
      );
    },
  );
  return StudyLog(
    entries: entries,
    fold: result,
    cards: cards,
    // An `untaught` card is not taught any more.
    fresh: fresh.where(result.scheduled.containsKey).toSet(),
  );
}

/// The period selector's spans.
enum StatsPeriod {
  /// The last 30 days.
  month(30),

  /// The last 365 days.
  year(365),

  /// Since the first entry.
  all(0);

  new(this.days);

  /// Days covered (0 = all).
  final int days;

  /// The first day of the span ending [today]; [first] = the log's first.
  int startDay(int today, int? first) => days > 0
      ? today - days + 1
      : (first == null || first > today ? today : first);
}
