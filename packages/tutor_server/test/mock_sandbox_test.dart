/// The parts of a mock with the real sandbox and with broken files.
@TestOn('linux')
library;

import 'dart:io';
import 'dart:math';

import 'package:code_runner/code_runner.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/mock/first_snippets.dart';
import 'package:tutor_server/src/mock/grades.dart';
import 'package:tutor_server/src/mock/more_snippets.dart';
import 'package:tutor_server/src/mock/palindrome.dart';
import 'package:tutor_server/src/mock/paper.dart';
import 'package:tutor_server/src/mock/paper_store.dart';
import 'package:tutor_server/src/mock/questions.dart';

const Map<PalindromeTask, String> _solutions = {
  .substring: '''
def longest_palindrome(s: str) -> str:
    best = ''
    for i in range(len(s)):
        for lo, hi in ((i, i), (i, i + 1)):
            while lo >= 0 and hi < len(s) and s[lo] == s[hi]:
                lo, hi = lo - 1, hi + 1
            best = max(best, s[lo + 1:hi], key=len)
    return best
''',
  .subsequence: '''
def longest_palindrome_subseq(s: str) -> int:
    old, row = [0] * (len(s) + 1), [0] * (len(s) + 1)
    for a in s:
        for j, b in enumerate(reversed(s)):
            row[j + 1] = old[j] + 1 if a == b else max(old[j + 1], row[j])
        old, row = row, old
    return old[-1]
''',
};

void main() {
  late Directory root;
  late List<String> warned;
  setUp(() {
    root = Directory.systemTemp.createTempSync('tutor_mock');
    addTearDown(() => root.deleteSync(recursive: true));
    warned = [];
  });

  test('each built-in snippet makes a question', () async {
    final questions = Questions(root, warn: warned.add);
    final all = [...firstSnippets, ...moreSnippets];
    final useless = [
      for (final one in all)
        if (await questions.checked(one) == null) one.code,
    ];
    expect(useless, isEmpty);
    expect(await questions.builtIn(Random(1), const {}), hasLength(10));
  });

  test('a right solution passes the hidden examples too', () async {
    for (final MapEntry(key: task, value: code) in _solutions.entries) {
      final results = await task.run(code, runExamples, isGraded: true);
      expect(results, hasLength(15));
      expect(results.where((one) => one['ok'] != true), isEmpty);
      expect(results.last['input'], '(long)');
    }
  });

  test('a broken paper that waits is dropped', () {
    final store = PaperStore(root, warn: warned.add);
    expect(store.take(), isNull);
    File('${root.path}/mocks_ready/bad.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"id"')
      ..setLastModifiedSync(DateTime(2020));
    store.stock(const Paper({'id': 'a', 'tasks': <Object?>[]}));
    expect(store.waiting, 2);
    expect(store.take()?.id, 'a');
    expect(store.waiting, 0);
    expect(warned.single, contains('bad.json'));
  });

  test('only the newest twenty are kept', () {
    final store = PaperStore(root, warn: warned.add);
    for (var at = 0; at < 22; at++) {
      store.save(Paper({'id': 'p$at'}));
      File('${root.path}/mocks/p$at.json')
          .setLastModifiedSync(DateTime(2020, 1, 1, 0, at));
    }
    store.save(const Paper({'id': 'last'}));
    final left = Directory('${root.path}/mocks').listSync();
    expect(left, hasLength(20));
    expect(store.load('last').id, 'last');
  });

  test('a half of a percent goes to the even number', () {
    expect(
      [
        for (final score in [1, 3, 5, 7]) percentOf(score, 8),
      ],
      [12, 38, 62, 88],
    );
    expect(percentOf(7, 14), 50);
    expect(percentOf(2, 3), 67);
  });
}
