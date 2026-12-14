/// `stats.forecast`: what the unlock forecast is computed from
/// (`tutor/forecast.py`, DOCS-contract-carry.md "Forecast").
library;

import 'package:tutor/model/json.dart';

/// Today as if it met its quota exactly, and the quotas of the days after.
class UnlockInputs {
  /// Creates the record.
  const new({
    required this.day,
    required this.quota,
    required this.carry,
    required this.left,
    required this.bank,
    required this.cap,
    required this.quotas,
    this.past = const [],
  });

  /// Parses `stats.forecast`.
  factory fromJson(Json j) => UnlockInputs(
    day: str(j, 'day'),
    quota: integer(j, 'quota'),
    carry: integer(j, 'carry'),
    left: integer(j, 'left'),
    bank: integer(j, 'bank'),
    cap: integer(j, 'cap'),
    quotas: listOf(j, 'quotas', (v) => (v! as num).toInt()),
    past: listOf(j, 'past', (v) => (v! as num).toInt()),
  );

  /// PC-local date `YYYY-MM-DD`.
  final String day;

  /// Today's quota.
  final int quota;

  /// Bank minutes the worker pays today (paid, or still to come).
  final int carry;

  /// Own minutes today's quota still asks.
  final int left;

  /// The bank tomorrow starts with.
  final int bank;

  /// The most the bank holds.
  final int cap;

  /// Each later day's quota, tomorrow first.
  final List<int> quotas;

  /// The quotas of this month's days before today, the 1st first (empty
  /// from an older worker).
  final List<int> past;

  /// Wire form.
  Json toJson() => {
    'day': day,
    'quota': quota,
    'carry': carry,
    'left': left,
    'bank': bank,
    'cap': cap,
    'quotas': quotas,
    'past': past,
  };
}
