/// Log builders for the Stats tests: November 2026, local time.
library;

import 'package:tutor/log/fsrs_fold.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/progress/anki_stats.dart';

int _n = 0;

/// [event] from [dev] with the next eid.
LoggedEvent ev(LogEvent event, {String dev = 'phone'}) => LoggedEvent(
  dev: dev,
  eid: 'E${(_n++).toString().padLeft(6, '0')}',
  event: event,
);

/// November [day] 2026 at [hour] local, in ms.
int at(int day, [int hour = 10]) =>
    DateTime(2026, 11, day, hour).millisecondsSinceEpoch;

/// A `taught` of [card].
TaughtEvent taught(String card, int at, {String subject = 'car'}) =>
    TaughtEvent(subject: subject, card: card, at: at);

/// A review of [card].
ReviewEvent review(
  String card,
  int at,
  Grade g, {
  String subject = 'car',
  int? dur,
}) => ReviewEvent(
  subject: subject,
  card: card,
  at: at,
  grade: g,
  rev: 1,
  durMs: dur,
);

/// Catalog entries (rev 1) for car's [cards].
Map<String, CardInfo> catalog(List<String> cards) => {
  for (final c in cards) 'car/$c': const CardInfo(rev: 1),
};

/// [card] taught at [from], then reviewed Easy on each due date until its
/// interval is 21 days or more, then once more (a mature review).
List<LoggedEvent> matureCard(String card, int from) {
  final events = [ev(taught(card, from))];
  var state = scheduler.first(
    Grade.good,
    DateTime.fromMillisecondsSinceEpoch(from, isUtc: true),
  );
  while (true) {
    final due = state.due;
    final mature = intervalOf(state) >= matureDays;
    events.add(ev(review(card, due.millisecondsSinceEpoch, Grade.easy)));
    if (mature) return events;
    state = scheduler.review(state, Grade.easy, due);
  }
}
