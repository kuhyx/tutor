/// Minutes of lessons and reviews are paid as in Python, and the history shows
/// the same.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:focus_project/focus_project.dart' hide CreditLedger;
import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/backfill.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/focus_beat.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/review_credit.dart';
import 'package:tutor_server/src/session_history.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

import 'fake_curriculum.dart';
import 'subjects.dart';
import 'transcripts.dart';
import 'twin.dart';

const _cases = 50;
final List<int> _key = utf8.encode('secret');

/// Reviews of two days and more before [now], and old rows without a module.
void _inventReviews(Directory root, double now) {
  final events = <Json>[];
  final ids = UlidGenerator(random: chance);
  final rows = <Object?>[];
  for (var many = chance.nextInt(160); many > 0; many--) {
    final at = ((now - chance.nextInt(rarely(5) ? 260000 : 60000)) * 1000)
        .round();
    final device = one(['pc', 'phone', 'phone', 'tablet']);
    final id = ids.next(at: at);
    events.add({
      'dev': device,
      'eid': id,
      'k': 'review',
      'at': at,
      's': one([...pickSubjects, 'gone']),
      'c': one(['c0-1', 'c1-1', 'no-such']),
      'r': 3,
      'rev': 1,
      if (!rarely(12)) 'dur_ms': one([2999, 3000, 20000, 60000, 90000]),
      if (device == 'pc' || rarely(20)) 'src': 'drill',
    });
    if (rarely(15)) {
      events.add({
        'dev': device, 'eid': ids.next(at: at + 1), 'k': 'review_undo', //
        'at': at + 1, 's': events.last['s'], 'c': events.last['c'], 'of': id,
      });
    }
    if (rarely(device == 'pc' ? 3 : 12)) {
      final day = localDay(at / 1000).day;
      rows.add(
        creditRow(
          (
            block: 1 + chance.nextInt(3),
            activeSeconds: 60,
            endedAt: at / 1000,
            checksPassed: 0,
            checksTotal: 0,
          ),
          1,
          device == 'pc'
              ? 'drill-${day.replaceAll('-', '')}-$many'
              : reviewSession(day, device),
          _key,
          now: now,
        ),
      );
    }
  }
  File('${root.path}/log.jsonl').writeAsStringSync(
    [for (final event in events) '${jsonEncode(event)}\n'].join(),
  );
  if (rarely(20)) {
    File('${root.path}/ledger.json').writeAsStringSync('broken');
  } else if (rows.isNotEmpty) {
    writeRows(File('${root.path}/ledger.json'), rows);
  }
}

/// Transcripts around [now]; gives their ids.
List<String> _inventSessions(Directory root, double now) {
  final folder = Directory('${root.path}/sessions')..createSync();
  return [
    for (var at = 0; at < 6; at++)
      () {
        final from = now - 150000 + 20000 * at;
        final day = localDay(from).day.replaceAll('-', '');
        final id = '$day-10${10 + at}00-ab0$at';
        final subject = rarely(5) ? null : one(pickSubjects);
        File('${folder.path}/$id.jsonl').writeAsStringSync(
          inventTranscript(
            subject: subject,
            from: from,
            // Python asks for no subject of a transcript with a cut line.
            isWhole: true,
          ).map((line) => '$line\n').join(),
        );
        return id;
      }(),
  ];
}

/// [text] without the folder and the JSON parser's own words in an error.
String _plain(String text) => text.replaceAll(
  RegExp(r'"[^"]*/ledger\.json is unreadable: [^"]*"'),
  '"the ledger is unreadable"',
);

Object? _named(Object? said) => jsonDecode(_plain(jsonEncode(said)));

/// The session [id] as `history.session_view` of Python gives it.
Json? _viewed(Store store, HistoryView view, String id) {
  final file = store.transcript(id);
  if (!isSessionId(id) || !file.existsSync()) return null;
  final talk = SessionReplay.of(file, warn: printOnFailure)?.conversation;
  if (talk == null) return null;
  return {
    ...view.listed(talk),
    'messages': talk.messages,
    'receipts': talk.receipts,
  };
}

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('tutor_credit'));
  tearDown(() => home.deleteSync(recursive: true));

  test('the rows and the views are those of Python', () async {
    final key = File('${home.path}/key')..writeAsBytesSync(_key);
    const subjects = [...pickSubjects, 'automation'];
    final cases = <Json>[];
    for (var at = 0; at < _cases; at++) {
      final now = 1791000000.0 + chance.nextInt(200) * 7000;
      final python = Directory('${home.path}/python$at')..createSync();
      inventSubjects(python);
      _inventReviews(python, now);
      final ids = _inventSessions(python, now);
      if (rarely(2)) {
        File('${python.path}/progress.json').writeAsStringSync(
          jsonEncode({
            'cards_done': {
              'c0': {'at': 'x', 'session': one(ids)},
            },
          }),
        );
      }
      final dart = Directory('${home.path}/dart$at')..createSync();
      for (final MapEntry(key: name, value: text) in filesOf(python).entries) {
        File('${dart.path}$name')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(text);
      }
      cases.add({
        'root': python.path, 'now': now, 'ids': [...ids, '../key'], //
        'day': one(ids).split('-').first, 'subject': one(pickSubjects),
        'live': one(ids), 'hidden': [one(ids)],
      });
    }
    final twin =
        (await askPython('credit_twin.py', {
              'key': key.path, 'cases': cases, 'subjects': subjects, //
            }))!
            as List<Object?>;
    final paid = {'review': 0, 'lesson': 0, 'tags': 0};
    for (final (at, one) in cases.indexed) {
      final root = Directory('${home.path}/dart$at');
      final now = one['now']! as double;
      final store = Store(
        root,
        clock: () => DateTime.utc(2026, 12, 30, 10, 11, 12),
      );
      final credit = UnitCredit(
        CreditLedger(
          LedgerPaths(folder: root, keyFile: key),
          warn: printOnFailure,
        ),
      );
      final all = fakeCurriculum(
        root,
        key: key,
        model: (_, _, _) => fail('no model'),
      );
      final reviews = [
        for (final more in [0, 3600])
          await payReviews(all, credit, now: now + more),
      ];
      final days = [
        for (var run = 0; run < 2; run++)
          await payDay(
            store,
            one['day']! as String,
            (units, session) => credit.pay(
              units,
              session,
              now: now,
              taughtOf: (_) => (
                subject: one['subject']! as String,
                module: 'm0',
                activity: null,
              ),
            ),
            warn: printOnFailure,
          ),
      ];
      final view = HistoryView(
        fronts: const {'c0': 'Front'},
        live: one['live']! as String,
        done: const {'c0'},
        archived: {...(one['hidden']! as List<Object?>).cast<String>()},
      );
      final said = {
        'reviews': reviews,
        'days': days,
        'open': [
          for (final subject in subjects)
            openTranscript(
              store,
              subject,
              done: {
                for (final MapEntry(key: id, value: row)
                    in (store.progress()['cards_done']! as Json).entries)
                  id: '${(row! as Json)['session']}',
              },
              warn: printOnFailure,
            )?.uri.pathSegments.last,
        ],
        'views': [
          for (final id in one['ids']! as List<Object?>)
            _viewed(store, view, id! as String),
        ],
        'total': credit.paidOn(now),
      };
      expect(_named(said), _named(twin[at]), reason: 'case $at');
      final python = Directory(one['root']! as String);
      // Python makes the id file and its locks; they say nothing.
      Map<String, String> kept(Directory folder) => {
        for (final MapEntry(key: name, value: text) in filesOf(folder).entries)
          if (!name.endsWith('.lock')) name: _plain(text),
      };
      expect(kept(root), kept(python), reason: 'case $at');
      paid['review'] = paid['review']! + reviews.expand((all) => all).length;
      paid['lesson'] = paid['lesson']! + days.first;
      paid['tags'] =
          paid['tags']! +
          '"activity": "review"'.allMatches(jsonEncode(twin[at])).length;
    }
    expect(paid['review'], greaterThan(50), reason: '$paid');
    expect(paid['lesson'], greaterThan(50), reason: '$paid');
  });

  test(
    'a paid minute of a listed subject beats once for the project',
    () async {
      final now = DateTime(2026, 12, 20, 12);
      final projects = FocusProjects(
        directory: Directory('${home.path}/focus')..createSync(),
        keyFile: File('${home.path}/key')..writeAsBytesSync(_key),
        clock: () => now,
        log: printOnFailure,
      );
      await projects.create(
        'car',
        name: 'Car',
        start: const Day(2026, 12, 1),
        end: const Day(2026, 12, 30),
        replaces: ['leetcode'],
        dailyMinutes: 60,
        unlockMinutes: 30,
        subjects: ['car'],
      );
      final credit = UnitCredit(
        CreditLedger(
          LedgerPaths(folder: home, keyFile: File('${home.path}/key')),
          warn: printOnFailure,
        ),
        beat: focusBeat(projects, warn: printOnFailure),
      );
      final at = secondsOf(now);
      final unit = (
        block: 1,
        activeSeconds: 60.0,
        endedAt: at - 30,
        checksPassed: 0,
        checksTotal: 0,
      );
      Future<int> pay(String session, String subject) async =>
          (await credit.payLesson(
            [unit],
            session,
            now: at,
            subject: subject,
            module: 'm',
          )).length;
      // Two at once: the second finds the minute paid.
      expect(await [pay('s', 'car'), pay('s', 'car')].wait, [1, 0]);
      expect(await pay('t', 'boat'), 1);
      final log = File('${home.path}/focus/activity.jsonl').readAsLinesSync();
      expect(log, hasLength(1));
      expect(jsonDecode(log.single), containsPair('ts', at - 30));
    },
  );
}
