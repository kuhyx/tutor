/// The lines of a phone go into the transcripts as Python puts them there.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/feedback_log.dart';
import 'package:tutor_server/src/phone_take.dart';
import 'package:tutor_server/src/store.dart';

import 'difference.dart';
import 'subjects.dart';
import 'transcripts.dart';
import 'twin.dart';

const _cases = 120;
const double _begin = 1791000000;

/// The lines a phone wrote of a session from [from] on: most of them as it
/// should, some that this PC must refuse.
List<Object?> _phoneLines(double from) {
  var at = from;
  var mono = 500.0;
  var boot = 'b1';
  Json line(String type, [Json more = const {}]) {
    final gap = one([2.5, 20, 45, 70, 200, 540, 601, 1500, -3]);
    at += gap;
    mono += rarely(6) ? gap / 3 : gap;
    if (rarely(15)) boot = 'b${chance.nextInt(4)}';
    return {
      'type': type,
      if (rarely(25))
        'logged_at': one<Object>([isoSeconds(DateTime.now()), 'no time', 7])
      else
        't': rarely(25) ? one<Object?>([null, 'x', -5, 0]) : at,
      if (!rarely(12)) 'boot': rarely(20) ? '' : boot,
      if (!rarely(12)) 'mono': rarely(20) ? 'x' : mono,
      if (rarely(12)) 'void': [0, 0],
      if (rarely(20)) 'phone_n': 77,
      ...more,
    };
  }

  return [
    if (!rarely(12))
      line('start', {
        'card': 'c0',
        'subject': one(pickSubjects),
        if (rarely(2)) 'carry_in': chance.nextInt(60),
      }),
    for (var many = chance.nextInt(9); many > 0; many--) ...[
      if (!rarely()) line('learner', {'text': 'żółw 🐢', 'msg_id': 'm$many'}),
      if (rarely(6)) line('resume', {'pending_at': 3}),
      if (rarely(6)) line('credit', {'recorded': rarely(3)}),
      if (!rarely())
        line('tutor', {
          'turn': {'message': 'Look.', 'questions': <Object?>[]},
        }),
      if (rarely(9)) line('next_card', {'card': 'c1'}),
      if (rarely(9)) line('follow_up_open'),
      if (rarely(15)) line(one(['error', 'prompt', 'rate', 'unheard'])),
      if (rarely(25)) line('start'),
      if (rarely(25)) line('phone_busy', {'spans': <Object?>[]}),
      if (rarely(25)) one<Object?>([null, 'text', 4, <Object?>[]]),
      if (rarely(60)) line('error', {'text': 'x' * 200000}),
      if (rarely(25)) line('handover'),
    ],
    if (rarely(2)) line('stop'),
    if (rarely(3)) line('handover'),
  ];
}

/// A name of a session that begins at [at].
String _idAt(double at, String tail) {
  final text = isoSeconds(
    DateTime.fromMillisecondsSinceEpoch((at * 1000).floor()),
  );
  final digits = text.substring(0, 19).replaceAll(RegExp('[-:]'), '');
  return '${digits.replaceFirst('T', '-')}-$tail';
}

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('tutor_phone'));
  tearDown(() => home.deleteSync(recursive: true));

  /// Both folders of the case [at] have [text] in [name], written at [time].
  void both(int at, String name, String text, double time) {
    for (final side in ['python', 'dart']) {
      File('${home.path}/$side$at/$name')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text)
        ..setLastModifiedSync(
          DateTime.fromMillisecondsSinceEpoch((time * 1000).round()),
        );
    }
  }

  Json inventCase(int at) {
    both(at, 'sessions/notes.jsonl', '{}\n', _begin);
    for (var other = chance.nextInt(3); other > 0; other--) {
      final from = _begin - 3000 + chance.nextInt(3000);
      both(
        at,
        'sessions/${_idAt(from, 'ab0$other')}.jsonl',
        inventTranscript(
          subject: one(pickSubjects),
          from: from - (rarely(4) ? 0 : 50000),
          isWhole: true,
        ).map((line) => '$line\n').join(),
        rarely(3) ? _begin - 90000 : _begin + 9000,
      );
    }
    // Lessons on this PC whose answer is open while the phone teaches.
    for (var open = chance.nextInt(5); open > 0; open--) {
      final from = _begin + 1200 * open + chance.nextInt(900);
      both(
        at,
        'sessions/${_idAt(from, 'ef0$open')}.jsonl',
        [
          {'type': 'start', 't': from, 'card': 'c0', 'subject': 'algebra'},
          {'type': 'learner', 't': from + 30, 'text': 'ok', 'msg_id': 'm1'},
          if (rarely(2))
            {
              'type': 'tutor',
              't': from + 60,
              'turn': {'message': 'Look.', 'questions': <Object?>[]},
            },
        ].map((event) => '${jsonEncode(event)}\n').join(),
        from + 60,
      );
    }
    final steps = <Json>[];
    for (var phone = 1 + chance.nextInt(2); phone > 0; phone--) {
      final from = _begin + chance.nextInt(2000);
      final session = _idAt(from, 'cd0$phone');
      final lines = _phoneLines(from);
      if (rarely(9)) {
        both(
          at,
          'sessions/$session.jsonl',
          '{"type": "start", "t": $from, "card": "c0"}\n{"type": "lea',
          from,
        );
      }
      for (var sent = 0, now = from; sent < lines.length || rarely(2);) {
        final next = sent + 1 + chance.nextInt(6);
        now += one([5, 60, 300, 900, 4000, 30000]);
        steps.add({
          'session': session,
          'device': rarely(15) ? 'other' : 'tel',
          'now': now,
          'paid': !rarely(4),
          'lines': {
            // Some come again, and some are lost on the way.
            for (var n = rarely(3) ? 0 : sent; n < next; n++)
              if (n < lines.length && !rarely(25)) '${n + 1}': lines[n],
          },
        });
        sent = rarely(5) ? sent : next;
      }
    }
    steps.sort(
      (one, two) => (one['now']! as double).compareTo(two['now']! as double),
    );
    return {'root': '${home.path}/python$at', 'steps': steps};
  }

  test('each batch of lines goes in as in Python', () async {
    final cases = [for (var at = 0; at < _cases; at++) inventCase(at)];
    final twin =
        (await askPython('phone_take_twin.py', cases))! as List<Object?>;
    final seen = {'taken': 0, 'refused': 0, 'held': 0, 'due': 0};
    for (final (at, one) in cases.indexed) {
      final root = Directory('${home.path}/dart$at');
      final reports = FeedbackLog(root, now: DateTime.now);
      final phones = PhoneTake(
        Store(root, clock: DateTime.now),
        reports,
        warn: printOnFailure,
      );
      final said = <Object?>[];
      for (final step in (one['steps']! as List<Object?>).cast<Json>()) {
        final session = step['session']! as String;
        final device = step['device']! as String;
        final now = step['now']! as double;
        final taken = phones.take(session, device, {
          for (final MapEntry(:key, :value) in (step['lines']! as Json).entries)
            int.parse(key): value,
        }, now);
        final asked = <String>[];
        await phones.settle(session, device, now, (one) async {
          asked.add(one);
          return step['paid']! as bool;
        });
        said.add([taken, phones.refused(session, device), asked]);
        seen['taken'] = seen['taken']! + taken;
      }
      String plain(String text) => text
          .replaceAll(root.path, '<root>')
          .replaceAll(one['root']! as String, '<root>');
      Object? told(Object? rows) => [
        for (final row in rows! as List<Object?>)
          [
            for (final key in ['category', 'text', 'phone_session'])
              (row! as Json)[key],
          ],
      ];
      final [theirs, theirReports] = twin[at]! as List<Object?>;
      expect(differenceOf(said, theirs), isNull, reason: 'case $at');
      expect(
        plain(jsonEncode(told(reports.read()))),
        plain(jsonEncode(told(theirReports))),
      );
      Map<String, String> files(Directory folder) => {
        for (final MapEntry(:key, :value) in filesOf(folder).entries)
          if (!key.contains('feedback')) key: value,
      };
      final mine = files(root);
      expect(
        differenceOf(mine, files(Directory(one['root']! as String))),
        isNull,
        reason: 'case $at',
      );
      for (final text in mine.values) {
        if (text.contains('"why"')) seen['refused'] = seen['refused']! + 1;
        if (RegExp(r'"settled": \d').hasMatch(text)) {
          seen['held'] = seen['held']! + 1;
        }
        if (text.contains('"due": true')) seen['due'] = seen['due']! + 1;
      }
    }
    printOnFailure('$seen');
    expect(seen.values, everyElement(greaterThan(5)), reason: '$seen');
  });
}
