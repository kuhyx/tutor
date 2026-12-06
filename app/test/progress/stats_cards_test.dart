import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/log/fsrs6.dart';
import 'package:tutor/log/fsrs_fold.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/progress/anki_stats.dart';

import 'stats_support.dart';

final _t = DateTime.utc(2026, 11, 10, 12);

FsrsCard _card({
  int ivl = 5,
  double s = 5,
  double d = 5,
  Duration since = Duration.zero,
}) {
  final last = _t.subtract(since);
  return FsrsCard(
    stability: s,
    difficulty: d,
    due: last.add(Duration(days: ivl)),
    lastReview: last,
  );
}

void main() {
  test('card counts: one state per catalog card', () {
    final log = replay(
      [
        ev(taught('learning', at(1))),
        ev(taught('young', at(1))),
        ev(review('young', at(4), Grade.good)),
        ...matureCard('mature', at(1)),
        ev(taught('flagged', at(1))),
        ev(const FlagEvent(subject: 'car', card: 'flagged', at: 1, rev: 1)),
        ev(taught('suspended', at(1))),
        ev(const FlagEvent(subject: 'car', card: 'suspended', at: 1, rev: 1)),
        ev(taught('gone', at(1))), // not in the catalog: not counted
      ],
      {
        ...catalog(['new', 'learning', 'young', 'mature', 'flagged']),
        'car/suspended': const CardInfo(rev: 1, suspended: true),
      },
    );
    final c = cardCounts(log);
    expect(c.all, [1, 1, 1, 1, 1, 1]);
    expect(
      (c.untaught, c.learning, c.young, c.mature, c.suspended, c.flagged),
      (1, 1, 1, 1, 1, 1),
    );
    expect(c.total, 6);
    expect(cardCounts(log.only('garden')).total, 0);
    expect(activeCards(log).keys.toSet(), {
      'car/learning',
      'car/young',
      'car/mature',
    });
  });

  test('forecast: overdue and later today on day 0, horizon, later', () {
    final now = _t;
    final cards = {
      'overdue': _card(ivl: 1, since: const Duration(days: 4)),
      'laterToday': _card(
        ivl: 1,
        since: const Duration(hours: 23, minutes: 59),
      ),
      'tomorrow': _card(ivl: 1),
      'in5': _card(),
      'in40': _card(ivl: 40),
    };
    // Later today only when it is due before midnight.
    final laterToday = dayOf(cards['laterToday']!.due) == dayOf(now);
    final f = forecast(cards, now, 30);
    expect(f.days, hasLength(31));
    expect(f.today, laterToday ? 2 : 1);
    expect(f.tomorrow, laterToday ? 1 : 2);
    expect(f.days[5], 1);
    expect(f.later, 1);
    expect(f.total, 4);
    final all = forecast(cards, now, null);
    expect(all.days, hasLength(41));
    expect((all.days[40], all.later), (1, 0));
    expect(forecast(const {}, now, null).days, hasLength(31));
    final one = forecast({'x': _card()}, now, 0);
    expect((one.today, one.tomorrow, one.later), (0, 0, 1));
  });

  test('daily load: the sum of 1/interval', () {
    expect(dailyLoad({'a': _card(ivl: 2), 'b': _card(ivl: 4)}), 0.75);
    expect(dailyLoad(const {}), 0);
  });

  test('intervals and stabilities: day buckets, digit labels, mean', () {
    final cards = {
      'a': _card(ivl: 1, s: 0.5),
      'b': _card(ivl: 4, s: 3),
      'c': _card(ivl: 30, s: 30),
      'd': _card(ivl: 400, s: 500),
    };
    final h = intervals(cards);
    expect(h.labels, [
      '<1',
      '1',
      '2',
      '3-6',
      '7-13',
      '14-20',
      '21-44',
      '45-89',
      '90-179',
      '180-364',
      '365+',
    ]);
    expect(h.counts, [0, 1, 0, 1, 0, 0, 1, 0, 0, 0, 1]);
    expect(h.mean, closeTo((1 + 4 + 30 + 400) / 4, 1e-9));
    expect(h.total, 4);
    final s = stabilities(cards);
    expect(s.counts, [1, 0, 0, 1, 0, 0, 1, 0, 0, 0, 1]);
    expect(intervals(const {}).mean, isNull);
  });

  test('difficulty as Anki shows it: 1..10 -> 0..100%, ten buckets', () {
    final h = difficulties({
      'easy': _card(d: 1),
      'mid': _card(d: 5.5),
      'hard': _card(d: 10),
    });
    expect(h.labels.first, '0%');
    expect(h.labels.last, '90%');
    expect(h.counts, [1, 0, 0, 0, 0, 1, 0, 0, 0, 1]);
    expect(h.mean, closeTo(0.5, 1e-9));
    expect(difficulties(const {}).mean, isNull);
  });

  test('retrievability now: the scheduler curve over whole days', () {
    final fresh = _card(s: 10);
    final old = _card(s: 10, since: const Duration(days: 10));
    final h = retrievabilities({'fresh': fresh, 'old': old}, _t.toLocal());
    expect(h.counts[9], 2); // 1.0 and 0.9 are both in the top bucket
    expect(h.mean, closeTo((1 + 0.9) / 2, 1e-9));
    final faded = retrievabilities({
      'x': _card(s: 1, since: const Duration(days: 300)),
    }, _t);
    expect(faded.mean, lessThan(0.5));
    expect(scheduler.retrievability(old, _t), closeTo(0.9, 1e-12));
  });
}
