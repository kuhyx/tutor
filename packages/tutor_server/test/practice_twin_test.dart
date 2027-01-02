/// The practice tasks and the chats about a problem are those of Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:code_runner/code_runner.dart';
import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/practice/repos.dart';
import 'package:tutor_server/src/relay/practice_handlers.dart';
import 'package:tutor_server/src/relay/rework_handlers.dart';
import 'package:tutor_server/src/store.dart';

import 'handler_rig.dart';
import 'random_lesson.dart';
import 'relay_rig.dart';
import 'subjects.dart';
import 'sync_rig.dart';
import 'twin.dart';

const _pages = [
  'https://en.wikipedia.org/wiki/A',
  'https://example.org/b',
  'https://example.org/gone',
];
const _loud =
    'import sys\nprint("x" * 5000)\nsys.stderr.write("🐢" * 4500)\n'
    'sys.exit(3)';
const _slugs = ['two-sum', 'word-break-ii'];
final _took = RegExp(r'\bms(\\*": ?)\d+');

String _sha(String text, int length) =>
    '${sha256.convert(utf8.encode(text))}'.substring(0, length);

String _id(int number) => number.toRadixString(16).padLeft(12, '0');

/// A repo of two commits, as text files of a data folder cannot hold one.
Future<Directory> _repos() async {
  final root = Directory.systemTemp.createTempSync('tutor_practice');
  addTearDown(() => root.deleteSync(recursive: true));
  final repo = '${root.path}/app';
  Directory('$repo/lib').createSync(recursive: true);
  Future<void> git(List<String> words) async {
    final done = await launch(
      'git',
      [
        '-c', 'user.name=t', '-c', 'user.email=t@example.com', //
        '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null',
        '-C', repo, ...words,
      ],
      environment: {
        'GIT_AUTHOR_DATE': '2026-10-01T12:00:00Z',
        'GIT_COMMITTER_DATE': '2026-10-01T12:00:00Z',
      },
    );
    expect(await done.exitCode, 0, reason: 'git $words');
  }

  File('$repo/README.md').writeAsStringSync('# Żółw 🐢\n');
  File('$repo/lib/a.dart').writeAsStringSync('void main() {}\n');
  File('$repo/lib/big.txt').writeAsStringSync('🐢x' * 9000);
  File('$repo/lib/big2.txt').writeAsStringSync('ż' * 11990);
  await git(['init', '-q']);
  await git(['add', '-A']);
  await git(['commit', '-q', '-m', 'First']);
  return root;
}

/// Serves each kind of question: it has the fields of all.
Json _reply() {
  final minutes = one([10, 10, 15, 15, 16, 0]);
  String long(String text) => rarely(6) ? '$text 🐢' * 3000 : ' $text ';
  return {
    'fits': !rarely(7),
    'why': one(['', ' It is all politics. ', 'ż' * 400]),
    'title': one(['', ' Weigh it ', '🐢 long' * 30]),
    'brief_md': rarely(9)
        ? ' '
        : rarely(9)
        ? 'No step here.'
        : 'Żółw waits.\n1. (10 min) Compare.\n 2) ($minutes min) Write.\n',
    'criteria': one([
      null,
      [' one ', '', 'two', 'three', 'four', 'ż' * 400],
      ['a'],
    ]),
    'starter': long('print(1)'),
    'files': one([
      null,
      ['lib/a.dart', ' lib/big.txt ', 'gone.txt', 'README.md'],
      ['lib/big.txt', 'lib/big2.txt', 'lib/big.txt'],
      ['lib/a.dart', 'lib/a.dart'],
    ]),
    'reply_md': one([null, 'Why so? 🐢', long('Think.')]),
    'verdict': one(['pass', 'pass', 'not_yet', 'none', 'maybe', null]),
    'cards': one<Object?>([
      null,
      [
        for (var left = chance.nextInt(8); left > 0; left--)
          if (rarely(9))
            'no card'
          else
            {
              'front': one([
                'What is 1?', 'what  IS 1?', 'When does it end?', '', //
                'What does a map hold? Żółw 🐢',
                'Which is ${chance.nextInt(99)}?', 'Awful. Is it! So?',
              ]),
              'back': one([
                '', 'It is so.', 'A map holds a key. And its value!', //
                'It ends when the left pointer meets the right one.',
              ]),
            },
      ],
    ]),
    if (rarely(3)) 'local': 'qwen3',
  };
}

Json _attachment() => one([
  {'repo': 'app', 'path': 'lib/a.dart'},
  {'repo': 'app', 'path': 'lib/big.txt'},
  {'repo': 'app', 'path': 'gone.txt'},
  {'repo': 'app', 'commit': '0123abc'},
  {'repo': 'nothing', 'path': 'a'},
]);

(String, Json) _practice() {
  final id = _id(1 + chance.nextInt(rarely() ? 9 : 3));
  return switch (chance.nextInt(8)) {
    < 3 => (
      'practice_open',
      () {
        final kind = one(['scenario', 'own_code', 'lab']);
        return <String, Object?>{
          'subject': one(pickSubjects),
          'module': one(['m0', 'm0', 'm1', 'm1', if (rarely(2)) 'm9']),
          'kind': kind,
          if (kind == 'own_code' && !rarely(4) || rarely(9))
            'repo': one(['app', 'app', 'app', 'nothing']),
          if (!rarely(3)) 'new': !rarely(3),
        };
      }(),
    ),
    < 6 => (
      'practice_turn',
      {
        'practice_id': id,
        'text': 'I would wait 🐢',
        if (rarely(3)) 'attach': _attachment(),
      },
    ),
    _ => (
      'practice_run',
      {
        'practice_id': id,
        'code': one(['print("żółw")', 'no box', _loud]),
      },
    ),
  };
}

(String, Json) _rework() {
  final (subject, module, slug) = (
    rarely(6) ? 'algebra' : gatedSubject,
    rarely() ? 'm9' : one(['m0', 'm1']),
    one(_slugs),
  );
  return rarely(3)
      ? ('rework_open', {'subject': subject, 'module': module, 'slug': slug})
      : (
          'rework_turn',
          {
            'rework_id': _sha('$subject/$module/$slug', 12),
            'text': 'Why a map?',
          },
        );
}

/// Cards that cite more than one page, and what the guard knows.
Map<String, String> _files(Directory data, List<String> noPage) => {
  for (final url in _pages.take(2))
    'sources/${_sha(url, 24)}':
        'Żółw waits. 🐢  ' * (url.endsWith('b') ? 2 : 2000),
  for (final subject in pickSubjects)
    'data/subjects/$subject/cards.json': jsonEncode({
      for (final MapEntry(:key, :value) in (jsonDecode(
        File('${data.path}/subjects/$subject/cards.json').readAsStringSync(),
      ) as Json).entries)
        key: {
          ...value! as Json,
          'source': one([..._pages, ...noPage]),
        },
    }),
  'data/none/history/two-sum.json': jsonEncode({
    'submissions': [
      {'timestamp': 1790000000, 'status': 'Accepted', 'code': 'x = 1'},
    ],
  }),
  'data/practice/${_id(7)}.json': '{broken',
  'data/practice/${_id(8)}.json': '[1]',
};

Future<List<Object?>> _play(
  List<(String, Json)> requests,
  Directory repos, {
  List<String> noPage = const [],
}) async {
  final rig = await RelayRig.open();
  changeFiles(rig.home, _files(rig.lesson.root, noPage));
  final replies = [for (var at = 0; at < 20; at++) _reply()];
  final asked = File('${rig.home.path}/asked.txt');
  var (answered, made) = (0, 0);
  rig.lesson.model = (rules, ask, form) async {
    asked.writeAsStringSync(
      '${pythonJsonEncode([rules, ask, form])}\n',
      mode: .append,
    );
    return jsonDecode(jsonEncode(replies[answered++ % replies.length])) as Json;
  };
  final practice = PracticeHandlers(
    Repos(repos, rig.lesson.root, log: rig.log, start: launch),
    newId: () => _id(++made),
    run: (code) => code == 'no box'
        ? throw const RunnerError('no bwrap here')
        : runScript(code),
  );
  return await HandlerTwin(
    rig,
    fakes: 'practice_fakes_twin',
    env: const {'TUTOR_GUARD_DATA': '~~/data/none'},
    more: {'replies': replies, 'repos': repos.path},
  ).check(
    {...practice.byKind, ...reworkHandlers},
    [
      for (final (at, (kind, body)) in requests.indexed)
        (
          now: rig.lesson.now + 100.5 * at,
          kind: kind,
          body: body,
          writes: const <List<Object?>>[],
        ),
    ],
    soften: (said) => said.replaceAllMapped(_took, (found) => 'ms${found[1]}0'),
  );
}

void main() {
  test('each practice task goes as in Python', () async {
    final repos = await _repos();
    final seen = <String, int>{};
    void count(String what) => seen[what] = (seen[what] ?? 0) + 1;
    for (var run = 0; run < 12; run++) {
      final said = await _play(
        [
          for (final kind in ['own_code', 'lab', 'scenario'])
            (
              'practice_open',
              {
                'subject': one(pickSubjects),
                'module': one(['m0', 'm1']),
                'kind': kind,
                if (kind == 'own_code') 'repo': 'app',
              },
            ),
          for (var at = 0; at < 24; at++) _practice(),
        ],
        repos,
        noPage: const [''],
      );
      for (final answer in said) {
        switch (answer) {
          case {'practice_id': _, 'files': final List<Object?> files}:
            count(files.isEmpty ? 'opened' : 'with files');
          case {'unfit': _}:
            count('unfit');
          case {'needs_repo': _}:
            count('needs a repo');
          case {'attached': final attached, 'passed': final int passed}:
            count(attached == null ? 'turn' : 'attached');
            if (passed > 0) count('passed');
          case {'returncode': _}:
            count('run');
          case ['refused', final String code, final String why, _]:
            count(why.contains('twice') ? 'twice' : code);
        }
      }
    }
    expect(seen.keys, hasLength(11), reason: '$seen');
    expect(seen.values, everyElement(greaterThan(1)), reason: '$seen');
  });

  test('each chat about a problem goes as in Python', () async {
    final repos = await _repos();
    var (added, refused, resumed) = (0, 0, 0);
    for (var run = 0; run < 12; run++) {
      for (final answer in await _play([
        for (final slug in _slugs)
          for (final module in ['m0', 'm1'])
            (
              'rework_open',
              {'subject': gatedSubject, 'module': module, 'slug': slug},
            ),
        for (var at = 0; at < 20; at++) _rework(),
      ], repos)) {
        switch (answer) {
          case {
            'cards': final List<Object?> cards,
            'refused': final List<Object?> no,
          }:
            added += cards.length;
            refused += no.length;
          case {'thread': final List<Object?> thread} when thread.isNotEmpty:
            resumed++;
        }
      }
    }
    expect(added, greaterThan(20));
    expect(resumed, greaterThan(3));
    expect(refused, greaterThan(3));
  });
}
