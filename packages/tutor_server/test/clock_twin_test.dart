/// The engagement clock and the signed minutes: as in Python, to the byte.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/clock.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/store.dart';

import 'subjects.dart' show chance, one, rarely;
import 'twin.dart';

const _sessions = ['s1', r's.2$', 'ż-3'];
const _taught = <Json>[
  {},
  {'subject': 'algebra', 'module': 'm1'},
  {'subject': 'leetcode-easy-algorithms-in-typescript', 'module': 'm1'},
  {'subject': 'algebra', 'module': 'm2', 'activity': 'review'},
];

/// Midnight of 2027-03-28 is near, when the local clock skips an hour.
final double _evening = secondsOf(DateTime(2027, 3, 27, 22));

Json _session() {
  var at = 1000.0;
  return {
    'carry': one([0.0, 0.0, 30.0, 59.5]),
    'busy': [
      for (var left = chance.nextInt(3); left > 0; left--)
        if (1000.0 + chance.nextInt(3000) case final from)
          [from, from + chance.nextInt(600)],
    ],
    'events': [
      for (var left = 10 + chance.nextInt(40); left > 0; left--)
        if (at += one([-5.0, 0.0, 3.25, 20.0, 61.5, 200.0, 600.0, 900.0])
            case final now)
          switch (one([
            'tutor', 'tutor', 'tutor', 'reply', 'reply', 'reply', 'restart', //
            'excuse', 'reopen', 'posed', 'result', 'dropped',
          ])) {
            'reply' => [
              'reply',
              now,
              [
                one(['ok', 'yes', 'it is a sum', 'nie', 'bo suma rośnie']),
                rarely(),
              ],
            ],
            'restart' => [
              'restart',
              now,
              one([null, now - 20, now - 700]),
            ],
            'result' => ['result', now, chance.nextBool()],
            final name => [name, now, null],
          },
    ],
  };
}

List<Object?> _tick(Json job) {
  final own = EngagementClock(
    carryIn: job['carry']! as double,
    busy: [
      for (final span in job['busy']! as List)
        ((span as List)[0] as double, span[1] as double),
    ],
  );
  final said = <Object?>[];
  List<double>? window({required bool isPending}) =>
      switch (own.openWindow(isPending: isPending)) {
        (final from, final until) => [from, until],
        null => null,
      };
  for (final event in job['events']! as List) {
    final [name as String, at as double, more] = event as List;
    switch (name) {
      case 'tutor':
        own.tutorMessage(at);
      case 'reply':
        final [text as String, isLow as bool] = more as List;
        own.userReply(at, text, isLowEffort: isLow);
      case 'restart':
        own.serverRestarted(at, pendingAt: more as double?);
      case 'excuse':
        own.excuseRestart(at);
      case 'reopen':
        own.reopened(at);
      case 'posed':
        own.checkPosed();
      case 'result':
        own.checkResult(at, isPassed: more as bool);
      default:
        own.checkDropped();
    }
    said.add([
      own.snapshot(),
      own.snapshot(at + 45),
      own.snapshot(at + 700),
      window(isPending: false),
      window(isPending: true),
      [
        for (final block in own.readyBlocks())
          [
            block.block, block.activeSeconds, block.endedAt, //
            block.checksPassed, block.checksTotal,
          ],
      ],
    ]);
  }
  return [
    said,
    [
      for (final (from, to) in own.counted) [from, to],
    ],
    own.activeSeconds,
  ];
}

/// Credits on one ledger: session, minutes, the last block, now, the module.
List<List<Object?>> _credits() {
  var at = _evening - chance.nextInt(3) * 86400;
  return [
    for (var left = 12; left > 0; left--)
      if (1 + chance.nextInt(90) case final block)
        [
          one(_sessions),
          1 + chance.nextInt(min(block, 60)),
          [block, block * 60.5, at += chance.nextInt(2400) + 0.25, 1, 2],
          at + 3,
          one(_taught),
        ],
  ];
}

Future<List<Object?>> _pay(CreditLedger ledger, List<Object?> steps) async {
  final said = <Object?>[];
  for (final step in steps) {
    final [session as String, minutes as int, last, now as double, taught] =
        step! as List;
    final [block, active, ended, passed, total] = last as List;
    final ready = (
      block: block as int,
      activeSeconds: active as double,
      endedAt: ended as double,
      checksPassed: passed as int,
      checksTotal: total as int,
    );
    final of = taught as Json;
    final got = await ledger.credit(
      ready,
      minutes,
      session,
      now: now,
      taught: (
        subject: of['subject'] as String?,
        module: of['module'] as String?,
        activity: of['activity'] as String?,
      ),
    );
    final day = localDay(now);
    said.add([
      [got.isRecorded, got.minutes, got.minutesToday, got.entryId, got.error],
      ledger.sessionMinutes(session).toList()..sort(),
      ledger.targetMinutes(now),
      [day.day, day.from, day.until],
    ]);
  }
  return said;
}

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('tutor_clock'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('the clock and the credits are as in Python', () async {
    final key = File('${folder.path}/key')..writeAsStringSync('mine');
    final sessions = [for (var i = 0; i < 300; i++) _session()];
    final ledgers = [
      for (var i = 0; i < 30; i++)
        (
          Directory('${folder.path}/dart$i')..createSync(),
          Directory('${folder.path}/python$i')..createSync(),
          _credits(),
        ),
    ];
    for (final (at, (ours, theirs, steps)) in ledgers.indexed) {
      if (at % 3 == 0) continue;
      // A row of old, one of nobody, and one that took an id.
      final text = at % 7 == 0
          ? '[]'
          : pythonJsonEncode({
              'entries': [
                _signed('s1-b2', _evening - 50, const {}),
                {..._signed('s1-m7', _evening, const {}), 'day': 'x'},
                1,
                _signed('${steps.first[0]}-m3', _evening, {'minutes': 2}),
              ],
            });
      for (final home in [ours, theirs]) {
        File('${home.path}/ledger.json').writeAsStringSync(text);
      }
    }
    final python =
        (await askPython('clock_twin.py', {
              'stalled': stalled,
              'clock': sessions,
              'credit': [
                for (final (_, theirs, steps) in ledgers)
                  {'folder': theirs.path, 'key': key.path, 'steps': steps},
              ],
            }))!
            as Json;
    final clock = python['clock']! as List;
    var blocks = 0;
    for (final (at, session) in sessions.indexed) {
      final said = jsonDecode(jsonEncode(_tick(session)));
      expect(said, clock[at], reason: 'session $at');
      if ((said as List)[2] as double >= 60) blocks++;
    }
    expect(blocks, greaterThan(20));
    final errors = <Object?>{};
    for (final (at, (ours, theirs, steps)) in ledgers.indexed) {
      final ledger = CreditLedger(
        LedgerPaths(folder: ours, keyFile: key),
        warn: printOnFailure,
      );
      final said = await _pay(ledger, steps);
      final other = (python['credit']! as List)[at] as List;
      for (final (step, receipt) in said.indexed) {
        final error = ((receipt! as List).first as List).last;
        errors.add('$error'.split(' ').first);
        // The names of the folders differ.
        expect(
          jsonEncode(receipt).replaceAll(ours.path, theirs.path),
          jsonEncode(jsonDecode(jsonEncode(other[step]))),
          reason: 'ledger $at, step $step',
        );
      }
      expect(
        File('${ours.path}/ledger.json').readAsStringSync(),
        File('${theirs.path}/ledger.json').readAsStringSync(),
      );
    }
    expect(errors, containsAll(['null', 'daily', 'entry_id']));
  }, timeout: const Timeout(Duration(minutes: 3)));
}

Json _signed(String id, double ended, Json detail) {
  final row = <String, Object?>{
    'kind': 'credit',
    'entry_id': id,
    'day': localDay(ended).day,
    'detail': {'ended_at': ended, ...detail},
  };
  return row..['hmac'] = rowSignature(row, utf8.encode('mine'));
}
