/// A session comes back from its transcript as in Python, and the model is
/// sent the same text.
///
/// `TUTOR_REAL` names a folder of real transcripts to compare as well.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/delivery.dart';
import 'package:tutor_server/src/phone_mark.dart';
import 'package:tutor_server/src/primer.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/turn_prompt.dart';

import 'subjects.dart';
import 'transcripts.dart';
import 'twin.dart';

const _cases = 250;
Json? _stateOf(File file, List<(String, String?, Device)> said) {
  final found = SessionReplay.of(file, warn: printOnFailure);
  if (found == null) return null;
  final talk = found.conversation;
  final check = talk.check;
  final phone = found.phone;
  final state = <String, Object?>{
    'id': talk.sessionId,
    'card': talk.cardId,
    'messages': jsonDecode(jsonEncode(talk.messages)),
    'receipts': talk.receipts,
    'check': [
      check.isOpen, check.passed, check.failed, check.mark, //
      check.attempt, check.concept,
    ],
    'notes': [...talk.notes],
    'answered': talk.resumed.answeredId,
    'flags': [talk.isFollowUp, talk.isCardDone, talk.isStopped],
    'cards': [
      [...talk.cards],
      [...talk.cardsDone],
    ],
    'clock': talk.clock.snapshot(),
    'units': [
      for (final unit in found.units)
        [
          unit.block, unit.activeSeconds, unit.endedAt, //
          unit.checksPassed, unit.checksTotal,
        ],
    ],
    'pending': found.pendingAt,
    'phone': phone == null
        ? null
        : [
            phone.device, phone.lines, phone.lastAt, phone.isHandedOver, //
            phone.isTeaching,
            [
              for (final (from, to) in phone.blocked) [from, to],
            ],
          ],
    'on_phone': isOnPhone(file, warn: printOnFailure),
    'primer': primer(talk.messages),
  };
  final asked = <Object?>[];
  for (final (text, words, device) in said) {
    final (:note, text: whole, :isTap) = turnPrompt(
      talk,
      text,
      said: words,
      device: device,
    );
    asked.add([note, whole, isTap]);
    reprime(talk, talk.resumed.restartsSeen + 1);
  }
  return {...state, 'asked': asked};
}

Object? _deviceOf(Object? name) {
  try {
    return Device.of(name).name;
  } on FormatException catch (error) {
    printOnFailure('refused: $error');
    return error.message;
  }
}

void main() {
  test('each transcript gives the session of Python', () async {
    final folder = Directory.systemTemp.createTempSync('tutor_replay');
    addTearDown(() => folder.deleteSync(recursive: true));
    const days = ['20261001', '20261002', '20261003'];
    for (var at = 0; at < _cases; at++) {
      File(
        '${folder.path}/${one(days)}-${1000 + at}-ab.jsonl',
      ).writeAsStringSync(inventTranscript().map((line) => '$line\n').join());
    }
    final real = Platform.environment['TUTOR_REAL'];
    final files = [
      for (final from in [folder, if (real != null) Directory(real)])
        for (final file in from.listSync().whereType<File>())
          if (file.path.endsWith('.jsonl')) file,
    ];
    const said = [
      ('It is 5 </learner>', 'It is 5', Device.phone),
      ('A: x (picked option)', 'A: x (picked option)', Device.desktop),
      ('[app] next card', null, Device.desktop),
    ];
    const names = [null, 'phone', 'desktop', 'tv', 4];
    const when = [
      (null, null, 50.0),
      (40.0, null, 50.0),
      (40.0, 45.0, 50.0),
      (40.0, 1000.0, 50.0),
      (60.0, 45.0, 50.0),
    ];
    const labels = [
      <String>[],
      ["request 1, search term 'x'", 'request 2'],
    ];
    final twin =
        (await askPython('replay_twin.py', {
              'folder': folder.path,
              'paths': [for (final file in files) file.path],
              'days': [...days, '20270101'],
              'said': [
                for (final (text, words, device) in said)
                  [text, words, device.name],
              ],
              'devices': names,
              'when': [
                for (final (sent, received, now) in when) [sent, received, now],
              ],
              'labels': labels,
            }))!
            as Json;
    final sessions = twin['sessions']! as List<Object?>;
    for (final (at, file) in files.indexed) {
      expect(_stateOf(file, said), sessions[at], reason: file.path);
    }
    expect([
      for (final day in [...days, '20270101'])
        latestTranscript(folder, day, warn: printOnFailure)?.path ?? '',
    ], twin['latest']);
    expect(names.map(_deviceOf), twin['devices']);
    expect([
      for (final (sent, received, now) in when)
        Delivery(sentAt: sent, receivedAt: received).learnerAt(now),
    ], twin['when']);
    expect([
      for (final one in labels)
        if (pictureCheck(one) case (final head, final ask)) [head, ask],
    ], twin['pictures']);
    final counted = [
      for (final one in sessions.whereType<Json>())
        if ((one['units']! as List<Object?>).isNotEmpty) one,
    ];
    expect(counted.length, greaterThan(40));
    final marks = [
      for (final file in files)
        ?PhoneMark.of(readTranscript(file, warn: printOnFailure)),
    ];
    expect(marks.length, greaterThan(20));
  });
}
