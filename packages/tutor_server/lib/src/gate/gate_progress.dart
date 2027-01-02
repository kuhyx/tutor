/// The minutes of today for the lock. It only reads the signed ledger.
library;

import 'dart:math';

import 'package:earned_time/earned_time.dart'
    show CreditReader, EarnedTime, tutor;
import 'package:python_compat/python_compat.dart' show Day;
import 'package:tutor_server/src/ledger_io.dart';

/// The [minutes] learned of the [quota] of the day; [paid] is the full reward.
typedef GateProgress = ({int minutes, int quota, bool paid});

/// The progress on [day], or null when the ledger or its key cannot be read.
///
/// Null is "could not check" and never "nothing done": the lock then stays and
/// shows a mark. The units are those that the reward is paid on, so what is
/// paid here is paid there too.
GateProgress? readProgress(
  LedgerPaths paths,
  Day day, {
  required void Function(String line) warn,
}) {
  try {
    final earned = EarnedTime(focus: null, log: warn);
    final units = earned.creditUnits(tutor, paths.ledger, paths.keyFile, day);
    if (units == null) {
      warn('tutor ledger or key unreadable; cannot check today');
      return null;
    }
    final most = tutor.fullUnits;
    final asked = earned.tutorQuotaOn(paths.ledger, paths.keyFile, day);
    final quota = max(asked ?? most, 1);
    // `units` is the floor of `minutes * most / quota`: the ceiling inverts it.
    final minutes = min(quota, (units * quota + most - 1) ~/ most);
    return (minutes: minutes, quota: quota, paid: units >= most);
  } on Object catch (error, trace) {
    warn('tutor ledger check failed: $error\n$trace');
    return null;
  }
}
