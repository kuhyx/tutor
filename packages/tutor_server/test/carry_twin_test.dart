/// The bank, the forecast and the minutes of a ledger are those of Python, and
/// so is the row that the bank writes.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/carry.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/forecast.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/ledger_pay.dart';
import 'package:tutor_server/src/own_minutes.dart';
import 'package:tutor_server/src/store.dart';

import 'subjects.dart';
import 'twin.dart';

const _cases = 60;
final Uint8List _key = utf8.encode('secret');

Json _row(Day day, int number) {
  final ended = secondsOf(day.start) + chance.nextInt(86400) + 0.5;
  final minutes = 1 + chance.nextInt(rarely(4) ? 90 : 30);
  if (rarely(5)) {
    return carryRow(
      (day: day, before: 0, target: minutes, prepaid: 0, banked: 0),
      _key,
      now: ended,
    );
  }
  final row = creditRow(
    (
      block: 90,
      activeSeconds: 5400,
      endedAt: ended,
      checksPassed: 1,
      checksTotal: 1,
    ),
    minutes,
    's${rarely(20) ? 1 : number}',
    _key,
    now: ended,
  );
  if (rarely(6)) {
    row
      ..['kind'] = guardCreditKind
      ..remove('hmac')
      ..['hmac'] = rowSignature(row, _key);
  }
  if (rarely(20)) row['hmac'] = 'forged';
  return row;
}

/// A ledger in [folder]; gives when to ask about it.
double _invent(Directory folder) {
  const first = Day(2026, 10, 15);
  // Past 1 April 2027, when the extra of the first quarter counts.
  final last = first + chance.nextInt(190);
  final often = 1 + chance.nextInt(4);
  final rows = [
    for (var day = first; day <= last; day += 1)
      for (var at = chance.nextInt(often + 1); at > 0; at--)
        _row(day, day.since(first) * 10 + at),
  ];
  if (!rarely(30)) writeRows(File('${folder.path}/ledger.json'), rows);
  if (rarely(30)) {
    File('${folder.path}/ledger.json').writeAsStringSync('broken');
  }
  return secondsOf(last.start) + 3600 * (1 + chance.nextInt(20));
}

Json _bank(Bank bank) => {
  'day': '${bank.day}', 'before': bank.before, 'target': bank.target, //
  'prepaid': bank.prepaid, 'banked': bank.banked,
};

void main() {
  test('the bank and the forecast are those of Python', () async {
    final home = Directory.systemTemp.createTempSync('tutor_carry');
    addTearDown(() => home.deleteSync(recursive: true));
    final key = File('${home.path}/key')..writeAsBytesSync(_key);
    final jobs = [
      for (var at = 0; at < _cases; at++)
        (
          python: Directory('${home.path}/python$at')..createSync(),
          dart: Directory('${home.path}/dart$at')..createSync(),
        ),
    ];
    final cases = <Json>[];
    for (final (:python, :dart) in jobs) {
      final now = _invent(python);
      for (final file in python.listSync().whereType<File>()) {
        file.copySync('${dart.path}/${file.path.split('/').last}');
      }
      final later = dayAt(now) + chance.nextInt(9);
      cases.add({
        'root': python.path, 'now': now, //
        'sim': one([
          '+15',
          '-20',
          '7@$later',
          ' -9@$later ',
          'x',
          '1@2026-01-01',
        ]),
      });
    }
    final twin =
        (await askPython('carry_twin.py', {'key': key.path, 'cases': cases}))!
            as List<Object?>;
    var spent = 0;
    for (final (at, job) in jobs.indexed) {
      final ledger = CreditLedger(
        LedgerPaths(folder: job.dart, keyFile: key),
        warn: printOnFailure,
      );
      final now = cases[at]['now']! as double;
      final today = dayAt(now);
      final paid = PaidDays.of(ledger.paid());
      final met = paid.metOn(today);
      final forecast = Forecast.of(paid, today, monthDays(today));
      List<String> walked;
      try {
        final simulation = parseSimulation(cases[at]['sim']! as String, today);
        walked = forecastLines(
          Forecast.fromJson(forecast.toJson()).walk(simulation),
        );
      } on FormatException catch (error) {
        printOnFailure('refused: $error');
        walked = ['refused'];
      }
      final own = ownMinutes(ledger, now);
      final before = [
        _bank(paid.bankOn(today)),
        {
          'day': '${met.day}', 'quota': met.quota, 'carry': met.carry, //
          'left': met.left, 'bank': met.bank,
        },
        forecast.toJson(),
        walked,
        [own.own, own.leetcode],
        minutesByDay(ledger),
      ];
      final banks = [
        for (var more = 0; more < 2; more++)
          switch (await spendCarry(ledger, now + more)) {
            null => null,
            final bank => _bank(bank),
          },
      ];
      if (banks.first?['prepaid'] case final int minutes when minutes > 0) {
        spent++;
      }
      expect([...before, banks], twin[at], reason: 'case $at: ${cases[at]}');
      expect(filesOf(job.dart), filesOf(job.python), reason: 'case $at');
    }
    expect(spent, greaterThan(20));
  });
}
