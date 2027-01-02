/// The commands of the tutor say, return and write what those of Python do.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/program/tutor_program.dart';

import 'difference.dart';
import 'lesson_fakes.dart';
import 'random_lesson.dart';
import 'subjects.dart';
import 'twin.dart';

const _rounds = 12;
final _ofNow = RegExp(
  r'"(at|eid|hmac|created|day)": ("[^"]*"|[\d.]+)|\d{8}-\d{6}',
);
const _guarded = 'leetcode-easy-algorithms-in-typescript';

String _plan(Directory home, String subject, {required bool isWhole}) {
  final plan = jsonDecode(
    File('${home.path}/data/subjects/$subject/plan.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final modules = [
    for (final module in plan['modules']! as List<Object?>)
      {
        for (final MapEntry(:key, :value)
            in (module! as Map<String, Object?>).entries)
          if (const {'id', 'title', 'summary', 'requires'}.contains(key))
            key: key == 'title' ? '$value, again' : value,
      },
  ];
  final file = File('${home.path}/shape.json')
    ..writeAsStringSync(
      jsonEncode({'modules': isWhole ? modules : modules.skip(1).toList()}),
    );
  return file.path;
}

List<List<String>> _lines(Directory home) {
  final subject = one(pickSubjects);
  final module = one(['m0', 'm1', 'm2', 'm9']);
  return [
    [
      'subject',
      one(['archive', 'unarchive']),
      one([...pickSubjects, 'nope']),
    ],
    ['subject', 'hide', subject],
    ['module-state', subject],
    ['coverage', subject],
    ['coverage', subject, module, if (rarely(2)) '--prune'],
    ['coverage', subject, '--prune'],
    [
      'review-due',
      one([_guarded, subject]),
    ],
    // A model reads the cards of a module that there is.
    ['regenerate', subject, 'm9'],
    ['regenerate', subject],
    [
      'forecast',
      if (rarely(2)) ...['--days', '${chance.nextInt(40)}'],
    ],
    [
      'forecast',
      '--sim',
      one(['+20', '-5', '+9@2099-01-01', 'much']),
    ],
    [
      'draw-cards',
      '--dry-run',
      if (rarely(2)) ...['--subject', subject],
    ],
    ['draw-cards', '--dry-run', '--new', '--limit', '2'],
    [
      ...[
        'merge-subjects',
        '--into',
        one(['both', 'algebra']),
      ],
      ...['--title', 'Both', if (rarely(2)) '--dry-run'],
      ...one([
        ['algebra', 'żuk'],
        ['algebra', _guarded],
        ['algebra', 'nope'],
      ]),
    ],
    [
      ...['reshape-subject', subject, if (rarely(2)) '--dry-run'],
      ...['--plan', _plan(home, subject, isWhole: !rarely(3))],
    ],
    for (final how in ['--retry', '--measure', '--prompt', '--dry-run'])
      [
        'postmortem',
        one(['stacks', 'stacks-1', '../stacks']),
        how,
      ],
    ['postmortem', 'stacks'],
    ['apply-postmortem', 'stacks'],
    ['signed-state', 'export', '${home.path}/data/state.json'],
    ['signed-state', 'absorb', '${home.path}/data/none.json'],
    ['signed-state', 'keep', '${home.path}/data/state.json'],
    ['mock-prebuild', '0'],
  ];
}

/// A home with new random data; what it says about now is from the twin too.
Directory _makeHome(Directory all, int round) {
  final home = Directory('${all.path}/$round')..createSync();
  final root = Directory('${home.path}/data')..createSync();
  inventSubjects(root);
  addFresh(root);
  // As on each PC that ran the tutor before.
  File('${root.path}/device_id')
      .writeAsStringSync('0f8fad5b-d9cb-469f-a165-70867728950e\n');
  File('${home.path}/key').writeAsStringSync('secret');
  writePhase(File('${home.path}/phase'));
  return home;
}

Map<String, String> _places(Directory home) => {
  'HOME': home.path,
  'TUTOR_DATA': '${home.path}/data',
  'TUTOR_KEY': '${home.path}/key',
  'TUTOR_THEORY_PHASE': '${home.path}/phase',
  'LEETCODE_GUARD_DATA': '${home.path}/guard',
};

Directory _copy(Directory from, String to) {
  final done = Process.runSync('cp', ['-r', from.path, to]);
  expect(done.exitCode, 0, reason: '${done.stderr}');
  return Directory(to);
}

/// What is in the files below [home], without the times of now.
Map<String, String> _filesOf(Directory home) => {
  for (final file in home.listSync(recursive: true).whereType<File>())
    file.path.substring(home.path.length).replaceAll(_ofNow, 'NOW'): file
        .readAsStringSync()
        .replaceAll(_ofNow, 'NOW')
        .replaceAll(home.path, 'HOME'),
};

void main() {
  test('each command does what the one of Python does', () async {
    final all = Directory.systemTemp.createTempSync('tutor_program');
    addTearDown(() => all.deleteSync(recursive: true));
    final cases = <({List<String> args, Directory mine, Directory theirs})>[];
    for (var round = 0; round < _rounds; round++) {
      final home = _makeHome(all, round);
      for (final args in _lines(home)) {
        final name = '${home.path}-${cases.length}';
        cases.add((
          args: args,
          mine: _copy(home, '$name-mine'),
          theirs: _copy(home, '$name-theirs'),
        ));
      }
    }
    List<String> at(Directory home, List<String> args) => [
      for (final one in args)
        one.replaceFirst(RegExp('^${all.path}/[0-9]+/'), '${home.path}/'),
    ];
    final said =
        (await askPython('program_twin.py', [
              for (final one in cases)
                {
                  'args': at(one.theirs, one.args),
                  'environment': _places(one.theirs),
                },
            ]))!
            as List<Object?>;
    final wrong = <String>[];
    for (final (index, one) in cases.indexed) {
      final out = StringBuffer();
      final code = await runTutor(
        at(one.mine, one.args),
        environment: _places(one.mine),
        repo: Directory('../..'),
        say: out.writeln,
        warn: (_) {},
      );
      final [theirCode, theirText as String] = said[index]! as List<Object?>;
      String plain(String text, Directory home) =>
          text.replaceAll(home.path, 'HOME').replaceAll(_ofNow, 'NOW');
      final found = differenceOf(
        [code, plain('$out', one.mine), _filesOf(one.mine)],
        [theirCode, plain(theirText, one.theirs), _filesOf(one.theirs)],
      );
      if (found != null) wrong.add('${one.args.join(' ')}: $found');
    }
    expect(wrong.take(8).join('\n'), '', reason: '${wrong.length} are wrong');
  });
}
