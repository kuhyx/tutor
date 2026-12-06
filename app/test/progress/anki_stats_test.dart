import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/log/fsrs6.dart';
import 'package:tutor/log/fsrs_fold.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/progress/anki_stats.dart';

import 'stats_support.dart';

void main() {
  test('dayOf / dateOfDay: local calendar days, any hour', () {
    final d = dayOf(DateTime(2026, 11, 5, 23, 59));
    expect(dayOf(DateTime(2026, 11, 5)), d);
    expect(dayOf(DateTime(2026, 11, 6)), d + 1);
    expect(dateOfDay(d), DateTime(2026, 11, 5));
    expect(dayOf(DateTime(2026, 11, 5, 12).toUtc()), d);
    expect(subjectOf('car/eng/x'), 'car');
  });

  test('replay: taught is a learn entry; reviews carry elapsed/last ivl', () {
    final log = replay([
      ev(taught('a', at(1))),
      ev(review('a', at(4), Grade.good, dur: 3000)),
      ev(review('a', at(4, 11), Grade.again)),
    ], catalog(['a']));
    final [learn, good, again] = log.entries;
    expect(learn.kind, EntryKind.learn);
    expect(learn.isReview, isFalse);
    expect(learn.passed, isFalse);
    expect(learn.forRetention, isFalse);
    expect(learn.day, dayOf(DateTime(2026, 11)));
    final first = scheduler.first(Grade.good, DateTime(2026, 11, 1, 10));
    expect(good.kind, EntryKind.young);
    expect(good.grade, Grade.good);
    expect(good.durMs, 3000);
    expect(good.elapsedDays, 3);
    expect(good.lastInterval, intervalOf(first));
    expect(good.passed, isTrue);
    expect(good.forRetention, isTrue);
    // The same-day repeat is a review, but not for retention.
    expect(again.passed, isFalse);
    expect(again.elapsedDays, 0);
    expect(again.forRetention, isFalse);
    expect(log.fresh, isEmpty);
    expect(log.firstDay, learn.day);
  });

  test('replay follows the fold: undo, double tap, untaught, re-taught', () {
    final undone = ev(review('a', at(4), Grade.again));
    final log = replay([
      ev(taught('a', at(1))),
      undone,
      ev(ReviewUndoEvent(subject: 'car', card: 'a', at: at(4), of: undone.eid)),
      ev(review('a', at(5), Grade.good)),
      // Another device 30 s later: an offline double tap, dropped.
      ev(review('a', at(5) + 30000, Grade.good), dev: 'tablet'),
      ev(review('b', at(5), Grade.good)), // b never taught
      ev(taught('c', at(2))),
      ev(UntaughtEvent(subject: 'car', card: 'c', at: at(3))),
      ev(taught('d', at(2))),
      ev(review('d', at(6), Grade.good)),
      ev(taught('d', at(7))), // re-taught: learning again
    ], catalog(['a', 'b', 'c', 'd']));
    expect(
      [for (final e in log.entries) '${e.key} ${e.kind.name} ${e.grade}'],
      [
        'car/a learn null',
        'car/c learn null',
        'car/d learn null',
        'car/a young Grade.good',
        'car/d young Grade.good',
        'car/d learn null',
      ],
    );
    expect(log.fresh, {'car/d'});
  });

  test('replay: a review after a 21+ day interval is mature', () {
    final events = matureCard('m', at(1));
    final log = replay(events, catalog(['m']));
    final last = log.entries.last;
    expect(last.kind, EntryKind.mature);
    expect(last.lastInterval, greaterThanOrEqualTo(matureDays));
    expect(log.entries.where((e) => e.kind == EntryKind.young), isNotEmpty);
  });

  test('only: one subject keeps its entries, cards and fresh keys', () {
    final log = replay(
      [ev(taught('a', at(1))), ev(taught('x', at(2), subject: 'garden'))],
      {
        ...catalog(['a']),
        'garden/x': const CardInfo(rev: 1),
      },
    );
    expect(log.only(null), same(log));
    final garden = log.only('garden');
    expect([for (final e in garden.entries) e.key], ['garden/x']);
    expect(garden.cards.keys, ['garden/x']);
    expect(garden.fresh, {'garden/x'});
    expect(garden.fold, same(log.fold));
    expect(log.only('none').firstDay, isNull);
  });

  test('periods: a month, a year, or since the first entry', () {
    expect(StatsPeriod.month.startDay(100, 1), 71);
    expect(StatsPeriod.year.startDay(400, 1), 36);
    expect(StatsPeriod.all.startDay(100, 7), 7);
    expect(StatsPeriod.all.startDay(100, null), 100);
    expect(StatsPeriod.all.startDay(100, 120), 100);
  });

  test('intervalOf: whole days from the last review to due', () {
    final t = DateTime.utc(2026, 11);
    final c = FsrsCard(
      stability: 1,
      difficulty: 5,
      due: t.add(const Duration(days: 12)),
      lastReview: t,
    );
    expect(intervalOf(c), 12);
  });
}
