import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/progress/anki_stats.dart';

const _d = 1000; // "today"

StudyEntry _learn(int day, [String key = 'car/a']) =>
    StudyEntry(key: key, day: day, kind: EntryKind.learn);

StudyEntry _rev(
  int day,
  Grade g, {
  String key = 'car/a',
  EntryKind kind = EntryKind.young,
  int elapsed = 3,
  int? dur,
}) => StudyEntry(
  key: key,
  day: day,
  kind: kind,
  grade: g,
  durMs: dur,
  elapsedDays: elapsed,
  lastInterval: kind == EntryKind.mature ? 30 : 3,
);

void main() {
  test('PassFail: totals, percent, sums', () {
    expect(const PassFail().percent, isNull);
    final p = const PassFail()
        .add(_rev(_d, Grade.good))
        .add(_rev(_d, Grade.again))
        .add(_rev(_d, Grade.hard));
    expect((p.passed, p.failed, p.total, p.percent), (2, 1, 3, 67));
    final sum = p + const PassFail(passed: 1);
    expect((sum.passed, sum.failed), (3, 1));
  });

  test('today: distinct cards, learned, again, correct, mature, minutes', () {
    final t = todayStats([
      _learn(_d - 1), // yesterday: not today
      _learn(_d, 'car/n'),
      _rev(_d, Grade.again, dur: 40000),
      _rev(_d, Grade.good, dur: 50000),
      _rev(_d, Grade.easy, key: 'car/m', kind: EntryKind.mature),
      _rev(_d, Grade.again, key: 'car/m', kind: EntryKind.mature),
    ], _d);
    expect(t.cards, 3);
    expect(t.learned, 1);
    expect((t.reviews.total, t.reviews.failed, t.reviews.percent), (4, 2, 50));
    expect((t.mature.total, t.mature.percent), (2, 50));
    expect(t.durMs, 90000);
    expect(t.minutes, 2);
    final none = todayStats(const [], _d);
    expect((none.cards, none.reviews.percent, none.minutes), (0, null, 0));
  });

  test('perDay: per kind and per rating inside the range only', () {
    final days = perDay(
      [
        _learn(_d - 3), // before the range
        _learn(_d - 2),
        _rev(_d - 2, Grade.hard),
        _rev(_d, Grade.good, kind: EntryKind.mature),
        _rev(_d + 1, Grade.good), // after it
      ],
      _d - 2,
      _d,
    );
    expect(days, hasLength(3));
    expect(days[0].kinds, [1, 1, 0]);
    expect(days[0].grades, [0, 1, 0, 0]);
    expect(days[0].total, 2);
    expect(days[1].total, 0);
    expect(days[2].kinds, [0, 0, 1]);
    expect(days[2].grades, [0, 0, 1, 0]);
  });

  test('summarize: days studied, means, answer time', () {
    final entries = [
      _rev(_d - 1, Grade.good, dur: 60000),
      _rev(_d - 1, Grade.good, dur: 60000),
      _rev(_d, Grade.again),
      _rev(_d - 9, Grade.good, dur: 999999), // outside
    ];
    final days = perDay(entries, _d - 3, _d);
    final s = summarize(days, entries, _d - 3, _d);
    expect((s.studied, s.days, s.total, s.durMs), (2, 4, 3, 120000));
    expect(s.perStudiedDay, 1.5);
    expect(s.perDay, 0.75);
    final empty = summarize(const [], const [], _d, _d - 1);
    expect((empty.perStudiedDay, empty.perDay), (0, 0));
  });

  test('activity and streaks: current, kept alive until today ends', () {
    final days = activity([
      _learn(_d - 10),
      _learn(_d - 9),
      _learn(_d - 8),
      _rev(_d - 8, Grade.good),
      _learn(_d - 2),
      _learn(_d - 1),
    ]);
    expect(days, {_d - 10: 1, _d - 9: 1, _d - 8: 2, _d - 2: 1, _d - 1: 1});
    final open = streaks(days, _d);
    expect((open.current, open.longest), (2, 3));
    final withToday = streaks({...days, _d: 4}, _d);
    expect(withToday.current, 3);
    expect(streaks(days, _d + 1).current, 0); // a day missed
    expect(streaks({_d + 5: 1}, _d).longest, 0); // future days ignored
    final none = streaks(const {}, _d);
    expect((none.current, none.longest), (0, 0));
  });

  test('retention spans cover the right days', () {
    expect(RetentionSpan.today.covers(_d, _d), isTrue);
    expect(RetentionSpan.today.covers(_d - 1, _d), isFalse);
    expect(RetentionSpan.yesterday.covers(_d - 1, _d), isTrue);
    expect(RetentionSpan.yesterday.covers(_d, _d), isFalse);
    expect(RetentionSpan.week.covers(_d - 6, _d), isTrue);
    expect(RetentionSpan.week.covers(_d - 7, _d), isFalse);
    expect(RetentionSpan.month.covers(_d - 29, _d), isTrue);
    expect(RetentionSpan.year.covers(_d - 365, _d), isFalse);
    expect(RetentionSpan.all.covers(0, _d), isTrue);
    expect(RetentionSpan.all.covers(_d + 1, _d), isFalse);
  });

  test('true retention: young/mature, a day apart or more, no learning', () {
    final t = trueRetention([
      _learn(_d),
      _rev(_d, Grade.again, elapsed: 0), // same-day repeat: out
      _rev(_d, Grade.good),
      _rev(_d, Grade.again),
      _rev(_d, Grade.hard, kind: EntryKind.mature),
      _rev(_d - 1, Grade.easy, kind: EntryKind.mature),
      _rev(_d - 40, Grade.again, kind: EntryKind.mature),
    ], _d);
    expect(t.keys, RetentionSpan.values);
    final today = t[RetentionSpan.today]!;
    expect((today.young.passed, today.young.failed), (1, 1));
    expect((today.mature.passed, today.mature.failed), (1, 0));
    final y = t[RetentionSpan.yesterday]!;
    expect((y.young.total, y.mature.percent), (0, 100));
    expect(t[RetentionSpan.month]!.mature.total, 2);
    expect(t[RetentionSpan.all]!.mature.percent, 67);
  });

  test('answer buttons: per young/mature from the first day', () {
    final b = answerButtons([
      _learn(_d),
      _rev(_d, Grade.again),
      _rev(_d, Grade.good),
      _rev(_d, Grade.easy, kind: EntryKind.mature),
      _rev(_d - 50, Grade.hard), // before the period
    ], _d - 30);
    expect(b[EntryKind.young], [1, 0, 1, 0]);
    expect(b[EntryKind.mature], [0, 0, 0, 1]);
    expect(b.containsKey(EntryKind.learn), isFalse);
  });

  test('binned: short lists unchanged, long ones summed in groups', () {
    expect(binned([1, 2, 3], 5), [1, 2, 3]);
    expect(binned([1, 2, 3, 4, 5], 2), [6, 9]);
    expect(binned(List.filled(366, 1), 60), [...List.filled(52, 7), 2]);
  });
}
