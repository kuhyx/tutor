/// The card sources, question paths, scopes and gates: the same as in Python,
/// on random subjects and on the deck of the repo.
@TestOn('linux')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/fan_out.dart';

import 'source_steps.dart';
import 'subjects.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('tutor_source'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('random subjects', () async {
    final seen = <String>{};
    for (var at = 0; at < 10; at++) {
      final said = await compareSources(
        folder,
        inventSubjects,
        // Not the moment of an invented event: a random id breaks that tie.
        firstTime + one([0, 30, 2000]) * hour + 1,
      );
      for (final word in ['no_card_left', 'locked', 'locked until', 'ż']) {
        if (said.contains(word)) seen.add(word);
      }
    }
    expect(seen, hasLength(4), reason: 'the cases are too easy: $seen');
  });

  test('a device id is made once', () {
    final file = File('${folder.path}/a/device_id');
    final made = deviceIdOf(file);
    expect(made, matches(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'));
    expect(made[14], '4');
    expect(deviceIdOf(file), made);
  });

  test('a fan keeps the order and ends every call before it fails', () async {
    var running = 0;
    var most = 0;
    Future<int> ask(int item) async {
      running++;
      if (running > most) most = running;
      await Future<void>.delayed(Duration(milliseconds: 40 - item));
      running--;
      return item.isEven || item < 30 ? item * 2 : throw StateError('$item');
    }

    final items = List.generate(30, (at) => at);
    expect(await fanOut(items, ask), [for (final item in items) item * 2]);
    expect(most, fanOutWidth);
    await expectLater(
      fanOut([33, 2, 31], ask),
      throwsA(isA<StateError>().having((e) => e.message, 'message', '33')),
    );
    expect(running, 0);
    expect(await fanOut(<int>[], ask), isEmpty);
  });
}
