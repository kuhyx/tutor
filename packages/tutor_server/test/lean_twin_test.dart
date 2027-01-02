/// The Lean check says the same on proofs as in Python, with a Lean that stays
/// open and with one that compiles each time.
@TestOn('linux')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/file_mode.dart';
import 'package:tutor_server/src/lean_check.dart';
import 'package:tutor_server/src/lean_repl.dart';
import 'package:tutor_server/src/request_error.dart';

import 'twin.dart';

const _long = 'a proof that is bad and longer than the others, ';
final List<Map<String, String>> _cards = [
  {'good': 'theorem a : True := trivial', 'bad': 'import X\n\nfine\n  bad\n'},
  {'w': 'warn', 's': 'skip', 'sly': 'ok\nsly', 'two': 'bad\nwarn\nsly'},
  {'no': ' \n', 'cheat': 'by native_decide', 'word': 'sorrys axiomatic'},
  {'only': ''},
  {'c': 'crash', 'g': 'garbage bad', 'ok': 'ok'},
  {'a': 'ok', 'lost': 'fine\nlost', 'b': 'bad'},
  {'silent': 'silent', 'b': 'ok'},
  {'silent': 'silent', 'b': 'bad'},
  {'long': '${_long * 20}\n${'bad żółw\n' * 40}'},
  {'h': 'hang'},
  {'after': 'bad'},
];

void main() {
  late Directory home;
  late File starts;
  late String lake;

  setUp(() {
    home = Directory.systemTemp.createTempSync('tutor_lean');
    starts = File('${home.path}/starts')..createSync();
    File('${home.path}/lakefile.toml').createSync();
    lake = '${home.path}/lake';
    final fake = File('test/fake_lean.py').absolute.path;
    File(lake).writeAsStringSync(
      '#!/bin/sh\nSTARTS=${starts.path} exec python3 $fake "\$@"\n',
    );
    File('${home.path}/repl').createSync();
    makeExecutable(File(lake));
  });
  tearDown(() => home.deleteSync(recursive: true));

  LeanCheck checker({String name = 'repl', int most = 400, Duration? idle}) {
    final repl = LeanRepl(
      binary: '${home.path}/$name',
      project: home.path,
      most: most,
      idle: idle ?? const Duration(minutes: 10),
    );
    addTearDown(repl.stop);
    return LeanCheck(
      repl: repl,
      lake: lake,
      warn: printOnFailure,
      cardLimit: const Duration(seconds: 2),
    );
  }

  test('says the same as Python, and starts Lean as often', () async {
    final python = await askPython('lean_twin.py', {
      'starts': starts.path,
      'lake': lake,
      'project': home.path,
      'binaries': ['${home.path}/repl', '${home.path}/none'],
      'cards': _cards,
    });
    final pythonStarts = starts.readAsStringSync();
    starts.writeAsStringSync('');
    final dart = <Object>[];
    for (final name in ['repl', 'none']) {
      final lean = checker(name: name);
      for (final codes in _cards) {
        try {
          dart.add(await lean.check(codes));
        } on RequestError catch (error) {
          dart.add([error.code.word, error.message]);
        }
      }
    }
    expect(dart, python);
    expect(starts.readAsStringSync(), pythonStarts);
  });

  test('a new Lean after the most checks', () async {
    await checker(most: 2).check({'a': 'ok', 'b': 'ok', 'c': 'ok'});
    expect(starts.readAsStringSync(), 'xx');
  });

  test('ends after a time without a check, and starts again', () async {
    final lean = checker(idle: const Duration(milliseconds: 300));
    await lean.check({'a': 'ok'});
    await Future<void>.delayed(const Duration(seconds: 1));
    final left = Process.runSync('pgrep', ['-f', '$lake env']);
    expect(left.stdout, isEmpty);
    expect(await lean.check({'b': 'bad'}), hasLength(1));
    expect(starts.readAsStringSync(), 'xx');
  });

  test('says that Lean is not installed', () {
    final lean = LeanCheck(
      repl: LeanRepl(binary: '/none', project: home.path),
      lake: null,
      warn: printOnFailure,
    );
    expect(
      () => lean.check({'a': 'ok'}),
      throwsA(
        isA<RequestError>().having(
          (error) => error.message,
          'message',
          contains('Lean is not installed'),
        ),
      ),
    );
  });
}
