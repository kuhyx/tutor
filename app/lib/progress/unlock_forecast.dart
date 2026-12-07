/// The unlock forecast: own minutes the evening gate asks on each coming
/// day, every day assumed to meet its quota exactly, plus one optional `±N`
/// simulation. A port of `tutor/forecast.py`'s `walk`;
/// `contract/forecast_vectors.json` keeps the two equal. Display only.
library;

import 'dart:math' as math;

import 'package:tutor/model/unlock_forecast.dart';

/// `delta` own minutes more (or fewer) than asked on `day` (UTC midnight).
typedef UnlockSim = ({DateTime day, int delta});

/// One projected day.
class UnlockDay {
  /// Creates the day.
  const new({
    required this.day,
    required this.quota,
    required this.carry,
    required this.required,
    required this.bank,
    this.simulated = 0,
  });

  /// The date (UTC midnight).
  final DateTime day;

  /// The day's quota.
  final int quota;

  /// Bank minutes the worker pays that day.
  final int carry;

  /// Own minutes the gate asks (today: still left).
  final int required;

  /// The bank the next day starts with.
  final int bank;

  /// The simulation's delta when it falls on this day.
  final int simulated;

  /// The simulation leaves the gate shut: fewer own minutes than asked.
  bool get unmet => required > 0 && simulated < 0;
}

/// `YYYY-MM-DD` as a UTC midnight.
DateTime utcDayOf(String iso) {
  final d = DateTime.parse(iso);
  return DateTime.utc(d.year, d.month, d.day);
}

/// Today, then each later day of [inputs], meeting the quota exactly (but
/// [sim]).
List<UnlockDay> walkUnlock(UnlockInputs inputs, {UnlockSim? sim}) {
  final today = utcDayOf(inputs.day);
  int extra(DateTime day) => sim != null && sim.day == day ? sim.delta : 0;

  var delta = extra(today);
  var bank = math.min<int>(inputs.cap, inputs.bank + math.max<int>(0, delta));
  final out = [
    UnlockDay(
      day: today,
      quota: inputs.quota,
      carry: inputs.carry,
      required: inputs.left,
      bank: bank,
      simulated: delta,
    ),
  ];
  for (var i = 0; i < inputs.quotas.length; i++) {
    final day = DateTime.utc(today.year, today.month, today.day + i + 1);
    final quota = inputs.quotas[i];
    final paid = math.min<int>(bank, quota);
    delta = extra(day);
    bank = math.min<int>(inputs.cap, bank - paid + math.max<int>(0, delta));
    out.add(
      UnlockDay(
        day: day,
        quota: quota,
        carry: paid,
        required: quota - paid,
        bank: bank,
        simulated: delta,
      ),
    );
  }
  return out;
}
