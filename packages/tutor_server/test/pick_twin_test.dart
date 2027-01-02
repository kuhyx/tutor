/// The pick, its refusals, the due gate and advance: the same as in Python, on
/// random subjects.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/store.dart';

import 'pick_steps.dart';
import 'subjects.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('tutor_pick'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('random subjects', () async {
    final seen = <String>{};
    final answers = await comparePicks(
      folder,
      [for (var i = 0; i < 60; i++) inventSubjects],
      [firstTime, firstTime + 30 * hour, firstTime + 2000 * hour],
    );
    for (final dart in answers) {
      for (final word in ['no_card_left', 'locked', 'unknown_card']) {
        if (jsonEncode(dart).contains('"$word"')) seen.add(word);
      }
      if (((dart['advance']! as Json)['changed']! as List).isNotEmpty) {
        seen.add('changed');
      }
    }
    expect(seen, hasLength(4), reason: 'the cases are too easy: $seen');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
