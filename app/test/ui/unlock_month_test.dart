// The month grid's cells, from the walk, the past quotas and the paid
// minutes (unlock_screen_test.dart drives the screen).
import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/progress/unlock_forecast.dart';
import 'package:tutor/ui/unlock_month.dart';

UnlockDay _day(int d, int quota, int required, {int sim = 0}) => UnlockDay(
  day: DateTime.utc(2026, 12, d),
  quota: quota,
  carry: quota - required,
  required: required,
  bank: 0,
  simulated: sim,
);

void main() {
  test('past days take the past quotas, later ones the walk', () {
    final cells = monthCells(
      days: [_day(3, 15, 15), _day(4, 30, 20, sim: 10), _day(5, 50, 50)],
      past: [15],
      done: {'2026-12-01': 20, '2026-12-03': 4},
    );
    expect(cells, hasLength(31));
    expect(
      [for (final c in cells.take(6)) c.mark],
      ['20/15', '-', '4/15', '30/20', '50', '-'],
    );
    expect(cells[0].met, isTrue);
    expect(cells[1].spoken, '12/02: no plan');
    expect(cells[1].met || cells[1].missed, isFalse);
    expect(cells[2].kind, MonthKind.today);
    expect(cells[2].spoken, '12/03: 4 of 15 minutes, open');
    expect(cells[2].missed, isFalse);
    expect(cells[3].met, isTrue);
    expect(cells[3].spoken, '12/04: 20 to do, simulated +10');
    expect(cells[4].met, isFalse);
  });

  test('a past day short of its ask is missed', () {
    final cells = monthCells(
      days: [_day(2, 15, 15)],
      past: [30],
      done: const {},
    );
    expect(cells.first.missed, isTrue);
    expect(cells.first.spoken, '12/01: 0 of 30 minutes, missed');
  });

  test('a simulated shortfall later is missed and shows 0 at least', () {
    final cells = monthCells(
      days: [_day(1, 15, 15), _day(2, 15, 10, sim: -20)],
      past: const [],
      done: const {},
    );
    expect(cells[1].mark, '0/10');
    expect(cells[1].missed, isTrue);
    expect(cells[1].unmet, isTrue);
  });
}
