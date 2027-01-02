/// The minutes of the ledger for the page with the numbers.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/carry.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/ledger_pay.dart';

/// What he earned himself on the day of [now]: the tutor minutes without the
/// carried ones, which pay the quota in the morning, and those of LeetCode.
({int own, int leetcode}) ownMinutes(CreditLedger ledger, double now) {
  final today = dayAt(now);
  int total(String kind) => [
    for (final MapEntry(key: id, value: (ended, minutes)) in ledger.paid({
      kind,
    }).entries)
      if (dayAt(ended) == today &&
          !(kind == creditKind && id.startsWith('carry-')))
        minutes,
  ].fold(0, (sum, minutes) => sum + minutes);
  return (own: total(creditKind), leetcode: total(guardCreditKind));
}

/// The paid minutes of each local day, at most [dailyCapMinutes].
Map<String, int> minutesByDay(CreditLedger ledger) {
  final days = <Day, int>{};
  for (final (ended, minutes) in ledger.paid().values) {
    days.update(dayAt(ended), (sum) => sum + minutes, ifAbsent: () => minutes);
  }
  return {
    for (final MapEntry(key: day, value: minutes) in days.entries)
      '$day': min(minutes, dailyCapMinutes),
  };
}
