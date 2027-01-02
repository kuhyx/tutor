/// The minutes that the evening gate will ask on each coming day. For a display
/// only: nothing here writes the ledger.
///
/// Each day from today on is taken to meet its quota exactly. One day may have
/// more or fewer minutes ([Simulation]), to show what that does to the others:
/// more go to the bank, fewer leave the gate shut and give the bank nothing.
///
/// The app does the same walk, and `contract/forecast_vectors.json` keeps the
/// two equal.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/carry.dart';
import 'package:tutor_server/src/ledger_pay.dart';
import 'package:tutor_server/src/store.dart';

/// The days ahead. A full bank lasts a week at the smallest quota.
const forecastDays = 14;

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
final _simulated = RegExp(r'^([+-]?\d+)(?:@(\d{4}-\d{2}-\d{2}))?$');

/// So many minutes more, or fewer, than asked on [day].
typedef Simulation = ({Day day, int delta});

/// One day of the walk. [carry] comes from the bank, [required] is still to be
/// studied, and [bank] is the balance of the next day.
typedef ForecastDay = ({
  Day day,
  int quota,
  int carry,
  int required,
  int bank,
  int simulated,
});

/// How many days after [today] the app shows: two weeks, or to the end of the
/// month.
int monthDays(Day today) {
  final next = Day(today.year + today.month ~/ 12, today.month % 12 + 1, 1);
  return max(forecastDays, next.since(today) - 1);
}

/// What the walk starts from.
class Forecast {
  /// Reads back what [toJson] gave.
  factory fromJson(Json raw) => Forecast._(
    (
      day: Day.parse(raw['day']! as String),
      quota: raw['quota']! as int,
      carry: raw['carry']! as int,
      left: raw['left']! as int,
      bank: raw['bank']! as int,
    ),
    (raw['quotas']! as List<Object?>).cast(),
    (raw['past'] as List<Object?>? ?? const []).cast(),
    raw['cap']! as int,
  );

  /// [today] and [count] days after it, from what was [paid].
  factory of(PaidDays paid, Day today, [int count = forecastDays]) =>
      Forecast._(
        paid.metOn(today),
        paid.quotasAfter(today, count),
        paid.quotasFrom(Day(today.year, today.month, 1), today - 1),
        bankCap,
      );

  const new _(this._today, this._quotas, this._past, this._cap);

  final Met _today;

  /// From tomorrow on.
  final List<int> _quotas;

  /// Of the days of this month before today.
  final List<int> _past;
  final int _cap;

  /// What the app gets as `stats.forecast`.
  Json toJson() => {
    'day': '${_today.day}',
    'quota': _today.quota,
    'carry': _today.carry,
    'left': _today.left,
    'bank': _today.bank,
    'cap': _cap,
    'quotas': _quotas,
    'past': _past,
  };

  /// Today, then each later day.
  List<ForecastDay> walk([Simulation? simulation]) {
    int extra(Day day) => simulation?.day == day ? simulation!.delta : 0;
    final first = extra(_today.day);
    var bank = min<int>(_cap, _today.bank + max(0, first));
    final days = <ForecastDay>[
      (
        day: _today.day,
        quota: _today.quota,
        carry: _today.carry,
        required: _today.left,
        bank: bank,
        simulated: first,
      ),
    ];
    for (final (at, quota) in _quotas.indexed) {
      final day = _today.day + (at + 1);
      final carry = min<int>(bank, quota);
      final delta = extra(day);
      bank = min<int>(_cap, bank - carry + max(0, delta));
      days.add((
        day: day,
        quota: quota,
        carry: carry,
        required: quota - carry,
        bank: bank,
        simulated: delta,
      ));
    }
    return days;
  }
}

/// Reads `+15` or `-20@2026-12-09`; a [FormatException] for anything else, or
/// for a day before [today].
Simulation parseSimulation(String text, Day today) {
  final found = _simulated.firstMatch(text.trim());
  if (found == null) {
    throw FormatException(
      'expected ±N[@YYYY-MM-DD], got ${pythonReprOf(text)}',
    );
  }
  final day = switch (found[2]) {
    final String text => Day.parse(text),
    null => today,
  };
  if (day < today) {
    throw FormatException('a simulation starts today or later, not $day');
  }
  return (day: day, delta: int.parse(found[1]!));
}

/// A line for each of [days].
List<String> forecastLines(List<ForecastDay> days) => [
  for (final (:day, :quota, :carry, :required, :bank, :simulated) in days)
    [
      '$day ${_weekdays[day.weekday - 1]}  quota ${'$quota'.padLeft(3)}',
      '  carry ${'$carry'.padLeft(3)}  need ${'$required'.padLeft(3)}',
      '  bank ${'$bank'.padLeft(3)}',
      if (simulated != 0) '  sim ${simulated > 0 ? '+' : ''}$simulated',
      if (simulated < 0 && required > 0) '  unmet',
    ].join(),
];
