/// The fixes of flagged cards, and what is written again after an outage, are
/// the same as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/flag_fix.dart';
import 'package:tutor_server/src/flag_scan.dart';
import 'package:tutor_server/src/lean_check.dart';
import 'package:tutor_server/src/lean_repl.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/outage_retry.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

import 'fake_curriculum.dart';
import 'subjects.dart';
import 'twin.dart';

const int _start = firstTime + 300 * hour;
const _rounds = 4;
const _pages = {
  'https://a.org/oil':
      'The oil cools the moving parts of the engine. A piston moves up and '
      'down in the cylinder. The spark plug lights the fuel.',
  'https://en.wikipedia.org/wiki/A':
      'The oil cools the moving parts of the engine. It is what it is and no '
      'more.',
};
final List<String> _subjects = [
  'algebra', 'chemistry', for (var n = 0; n < 10; n++) 'more-$n', //
];

Json _part() => {
  'front': rarely()
      ? ''
      : one(['What cools the engine?', 'What moves up and down?', 'What?']),
  'back': one(['The oil cools the moving parts.', 'The piston.']),
  'code': one(['', 'theorem a', 'theorem bad']),
  'source': one(['', 'https://a.org/oil', 'https://a.org/none']),
  'quote': one(['oil cools', '']),
};

Json? _fix() => rarely(20)
    ? null
    : {
        ..._part(),
        if (rarely(2)) ...{'front': '', 'back': '', 'source': ''},
        'before': [if (rarely(2)) _part(), if (rarely(3)) _part()],
        'requires': [
          if (rarely(2)) one(['c0-1', 'c1-1', 'zz']),
        ],
        'note': one(['done', 'again', 'Żółw', '']),
        'module': {
          'title': rarely(4) ? one(['First  things', 'Oil']) : '',
          'summary': 'What  it does',
        },
        'subject': {
          'id': rarely(5)
              ? one(['chemistry', 'chemistry/m0', 'algebra/m9', ' nothing '])
              : '',
          'goal': rarely(6) ? one(['Learn  oil', 'To know gears']) : '',
        },
      };

const Json _plan = {
  'title': 'Oil',
  'notes': '',
  'profile': {'domain': 'oil'},
  'modules': [
    {'id': 'a', 'title': 'A', 'summary': '', 'requires': <String>[]},
    {
      'id': 'b',
      'title': 'B',
      'summary': '',
      'requires': ['a'],
    },
    {'id': 'c', 'title': 'C', 'summary': '', 'requires': <String>[]},
  ],
};

/// Refuses each proof with `bad` and each empty one.
class _Lean extends LeanCheck {
  new()
    : super(
        repl: LeanRepl(binary: '', project: ''),
        lake: null,
        warn: printOnFailure,
      );

  @override
  Future<Map<String, String>> check(Map<String, String> codes) async => {
    for (final MapEntry(key: name, value: code) in codes.entries)
      if (code.isEmpty || code.contains('bad')) name: 'it is bad',
  };
}

Json _read(File file) => jsonDecode(file.readAsStringSync()) as Json;

/// Flags cards, gives two subjects Lean, and has an outage fail modules.
void _trouble(Directory root) {
  final ids = UlidGenerator(random: chance);
  final log = StringBuffer();
  for (final (at, subject) in _subjects.indexed) {
    final folder = '${root.path}/subjects/$subject';
    final cards = _read(File('$folder/cards.json'));
    for (final MapEntry(key: id, value: card) in cards.entries) {
      for (var n = chance.nextInt(3); n > 0; n--) {
        final event = {
          'dev': 'phone', 'eid': ids.next(at: firstTime + n), 'k': 'flag', //
          'at': firstTime + n, 's': subject, 'c': id,
          'rev': rarely() ? 9 : (card! as Json)['rev'],
          'reason': one(['too hard', 'Co to?', '']),
        };
        log.writeln(jsonEncode(event));
      }
    }
    final profile = {
      'domain': 'x',
      if (at < 2) 'code_check': 'lean',
      if (at == 3) 'card_style': 'Short.',
    };
    File('$folder/profile.json').writeAsStringSync(jsonEncode(profile));
    final plan = _read(File('$folder/plan.json'));
    for (final raw in plan['modules']! as List<Object?>) {
      final module = raw! as Json;
      if (module['status'] == 'failed') {
        module['error_kind'] = one(['claude_limit', 'model_failed']);
      }
    }
    File('$folder/plan.json').writeAsStringSync(jsonEncode(plan));
    if (at > 8) {
      final meta = File('$folder/meta.json');
      meta.writeAsStringSync(
        jsonEncode({
          ..._read(meta),
          'status': 'failed',
          'error': 'x',
          'error_kind': at == 9 ? 'other' : 'claude_network',
        }),
      );
    }
  }
  File('${root.path}/log.jsonl')
      .writeAsStringSync('$log', mode: FileMode.append);
  final run = {
    'started': firstTime + 2,
    'units': [
      {'subject': 'more-1', 'module': 'm0'},
    ],
  };
  File('${root.path}/redraft/run.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(jsonEncode(run));
  final outage = {'start': 1000, 'end': 2000, 'reason': 'rate_limit'};
  File('${root.path}/unavailable.jsonl')
      .writeAsStringSync('${jsonEncode(outage)}\n');
}

Object? _shown(FixOutcome done) => [
  done.isDone, done.note, done.added.title, done.added.module, //
  done.added.need, done.cards, done.rev, done.tries, done.why,
];

void main() {
  test('the fixes and the retries are those of Python', () async {
    final home = Directory.systemTemp.createTempSync('tutor_flags');
    addTearDown(() => home.deleteSync(recursive: true));
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final python = Directory('${home.path}/python')..createSync();
    final dart = Directory('${home.path}/dart')..createSync();
    inventSubjects(python, _subjects);
    _trouble(python);
    copySubjects(python, dart);
    for (final name in ['redraft/run.json', 'unavailable.jsonl']) {
      File('${dart.path}/$name')
        ..createSync(recursive: true)
        ..writeAsStringSync(File('${python.path}/$name').readAsStringSync());
    }
    const retries = [1500, 2500, 2600, 5000];
    final twin =
        (await askPython('flags_twin.py', {
              'root': python.path,
              'key': key.path,
              'at': _start,
              'pages': _pages,
              'rounds': _rounds,
              'retries': retries,
              'plan': _plan,
              'fixes': [for (var n = 0; n < 97; n++) _fix()],
            }))!
            as Json;
    final calls = [...(twin['calls']! as List<Object?>).cast<List<Object?>>()];
    final total = calls.length;
    var now = _start;
    late final Curriculum all;
    Future<Json> model(String rules, String prompt, Json form) async {
      final number = total - calls.length;
      final call = calls.removeAt(0);
      expect(prompt, call[1]);
      expect(rules, call[0]);
      expect(form, call[2]);
      final answer = call[3];
      if (answer is! Json) throw const RequestError(.modelError, 'no luck');
      if (answer['note'] == 'again') {
        // He flags the card once more while the model writes.
        final shown = prompt.split('The flagged card:\n')[1];
        final card = jsonDecode(shown.split('\n\nThe l').first) as Json;
        final id = card['id']! as String;
        final subject = prompt.split('Subject: ')[1].split(';').first;
        all.log.append([
          {
            'dev': 'phone',
            'eid': '01KZZZZZZZZZZZZZZZZZZZ${'$number'.padLeft(4, '0')}',
            'k': 'flag', 'at': now, 's': subject, 'c': id, //
            'rev': all.subjects.cards(subject)[id]!.rev, 'reason': 'more',
          },
        ]);
      }
      return answer;
    }

    all = fakeCurriculum(
      dart,
      key: key,
      model: model,
      pages: _pages,
      clock: () => now,
    );
    final expected = [...twin['out']! as List<Object?>];
    void same(Object? found) => expect(
      jsonDecode(jsonEncode(found)),
      expected.removeAt(0),
      reason: '${expected.length} are left',
    );
    final fixer = FlagFixer(CardEditor(all), _Lean(), wait: () async {});
    var fixed = 0;
    for (var round = 0; round < _rounds; round++) {
      now += 1000;
      final flagged = FlagScan(all).open();
      same([
        for (final one in flagged)
          [one.subject, one.module, one.card, one.ids, one.reasons],
      ]);
      for (final one in flagged) {
        try {
          final done = await fixer.fix(one);
          if (done.isDone) fixed++;
          same(_shown(done));
        } on RequestError catch (error) {
          same([error.code.word, error.message]);
        }
      }
    }
    final retry = OutageRetry(all, OutageLog(dart, warn: printOnFailure));
    for (final at in retries) {
      same([
        for (final (subject, module) in retry.modules(at.toDouble()))
          [subject, module],
      ]);
      for (final (subject, _) in retry.plans(at.toDouble())) {
        same([subject, await retry.redraft(subject)]);
      }
    }
    expect(fixed, greaterThan(5));
    expect(expected, isEmpty);
    expect(calls, isEmpty);
    expect(filesOf(dart), filesOf(python));
  });
}
