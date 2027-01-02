/// The bank: minutes past the quota of a day pay later days.
///
/// The balance is never stored. It comes from the verified ledger each time,
/// day by day from [carryFrom]: a day gives what it paid past its quota and
/// takes the carried minutes that the ledger has for it, and the bank holds
/// from 0 to [bankCap]. The contract is `DOCS-contract-carry.md`.
///
/// Today gets the balance, at most its quota. [spendCarry] raises the ledger to
/// that with one signed row, `carry-<day>-m<n>`, where `n` is all that the day
/// gets: a second run writes nothing, and a later, larger number writes only
/// the difference. Only the live worker spends.
library;

import 'dart:io';
import 'dart:math';

import 'package:earned_time/earned_time.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/ledger_pay.dart';
import 'package:tutor_server/src/store.dart';

/// The first day whose extra minutes are kept.
const carryFrom = Day(2026, 10, 23);

final _carryId = RegExp(r'^carry-\d{4}-\d{2}-\d{2}-m\d+$');

/// The bank on one day: the balance at its start ([before]), the carried
/// minutes that it gets ([target]) and has ([prepaid]), and the balance after
/// it so far ([banked]).
typedef Bank = ({Day day, int before, int target, int prepaid, int banked});

/// A day that meets its quota exactly: the minutes [carry] from the bank, those
/// still [left] to study, and what the [bank] holds on the next day.
typedef Met = ({Day day, int quota, int carry, int left, int bank});

/// The local day of [seconds].
Day dayAt(double seconds) => dayOfSeconds(seconds)!;

/// The minutes that the ledger pays for each day.
class PaidDays {
  /// From the rows that pay.
  factory of(Paid paid) {
    final totals = <Day, int>{};
    final carried = <Day, int>{};
    for (final MapEntry(key: id, value: (ended, minutes)) in paid.entries) {
      final day = dayAt(ended);
      totals[day] = (totals[day] ?? 0) + minutes;
      if (_carryId.hasMatch(id)) {
        carried[day] = (carried[day] ?? 0) + minutes;
      }
    }
    return PaidDays._(totals, carried);
  }

  const new _(this._totals, this._carried);

  final Map<Day, int> _totals;
  final Map<Day, int> _carried;

  /// What the pace of the year asks for a day, else the quota of its weekday.
  static int _quotaOf(Day day, Map<Day, int> asks) =>
      asks[day] ?? tutorQuotaFor(day) ?? dailyTargetMinutes;

  int _paidOn(Day day) => _totals[day] ?? 0;

  /// The bank on [today].
  Bank bankOn(Day today) {
    if (today < carryFrom) {
      return (day: today, before: 0, target: 0, prepaid: 0, banked: 0);
    }
    final asks = yearAsks(_totals, today);
    int after(Day day, int balance) => _balanceAfter(
      balance,
      paid: _paidOn(day),
      carried: _carried[day] ?? 0,
      quota: _quotaOf(day, asks),
    );
    var balance = 0;
    for (var day = carryFrom; day < today; day += 1) {
      balance = after(day, balance);
    }
    return (
      day: today,
      before: balance,
      target: min(balance, _quotaOf(today, asks)),
      prepaid: _carried[today] ?? 0,
      banked: after(today, balance),
    );
  }

  /// [today] raised to its quota, with the carried minutes still to be written.
  /// What he studied past the quota stays in the bank.
  Met metOn(Day today) {
    if (today < carryFrom) {
      final quota = _quotaOf(today, const {});
      final left = max(0, quota - _paidOn(today));
      return (day: today, quota: quota, carry: 0, left: left, bank: 0);
    }
    final bank = bankOn(today);
    final quota = _quotaOf(today, yearAsks(_totals, today));
    final due = max(0, bank.target - bank.prepaid);
    final paid = _paidOn(today) + due;
    final left = max(0, quota - paid);
    final carry = bank.prepaid + due;
    return (
      day: today,
      quota: quota,
      carry: carry,
      left: left,
      bank: _balanceAfter(
        bank.before,
        paid: paid + left,
        carried: carry,
        quota: quota,
      ),
    );
  }

  /// The quotas of the [count] days after [today], if each day from [today] on
  /// meets its own.
  List<int> quotasAfter(Day today, int count) {
    if (count <= 0) return const [];
    final asks = yearAsks(_totals, today + count, metFrom: today);
    return [
      for (var ahead = 1; ahead <= count; ahead++)
        _quotaOf(today + ahead, asks),
    ];
  }

  /// The quotas from [first] to [last], as the gate asked them.
  List<int> quotasFrom(Day first, Day last) {
    if (last < first) return const [];
    final asks = yearAsks(_totals, last);
    return [for (var day = first; day <= last; day += 1) _quotaOf(day, asks)];
  }
}

int _balanceAfter(
  int balance, {
  required int paid,
  required int carried,
  required int quota,
}) {
  final extra = max(0, min(paid, dailyCapMinutes) - quota);
  return max(0, min(bankCap, balance - carried + extra));
}

/// The signed row that raises the carried minutes of a day to the target.
Json carryRow(Bank bank, List<int> key, {required double now}) {
  final session = 'carry-${bank.day}';
  final row = <String, Object?>{
    'kind': creditKind,
    'entry_id': '$session-m${bank.target}',
    'day': '${bank.day}',
    'created_at': now,
    'detail': <String, Object?>{
      'session_id': session,
      'block': bank.target,
      'minutes': bank.target - bank.prepaid,
      'ended_at': now,
      'carry': true,
    },
  };
  return row..['hmac'] = rowSignature(row, key);
}

/// Writes what today still gets from the bank at [now], in seconds. Gives the
/// bank after it, or null when that failed.
Future<Bank?> spendCarry(CreditLedger ledger, double now) async {
  final CreditLedger(:paths, :warn) = ledger;
  final key = readKey(paths.keyFile, warn: warn);
  if (key == null) return null;
  Bank read() =>
      PaidDays.of(payingRows(readRows(paths.ledger), key)).bankOn(dayAt(now));
  try {
    return await withLedger(paths.lock, () async {
      final bank = read();
      if (bank.target <= bank.prepaid) return bank;
      final (:refusal, :paid) = ledger.appendRow(
        carryRow(bank, key, now: now),
        key,
      );
      final after = read();
      warn(
        'carry-over: ${bank.day} paid $paid min (${refusal ?? 'ok'}); '
        'banked ${after.banked}',
      );
      return after;
    });
  } on LedgerError catch (error) {
    warn('carry-over not spent: $error');
  } on IOException catch (error) {
    warn('carry-over not spent: $error');
  }
  return null;
}
