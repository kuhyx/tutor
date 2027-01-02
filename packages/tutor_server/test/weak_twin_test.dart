/// Checks, taps, weak turns and the calls of the local model, as in Python.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:tutor_server/src/clock.dart';
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/isolation.dart';
import 'package:tutor_server/src/local_model.dart';
import 'package:tutor_server/src/local_session.dart';
import 'package:tutor_server/src/picked.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/turn.dart';
import 'package:tutor_server/src/weak_model.dart';
import 'package:tutor_server/src/weak_rules.dart';

import 'twin.dart';

final _random = Random(5);

T _one<T>(List<T> from) => from[_random.nextInt(from.length)];

String _question() => _one([
  'What does 2 + 2 give?',
  'Why is that?',
  'Say it in one short sentence',
  'Zapytaj własnymi słowami o to',
  'Uzasadnij wybór',
  'żwhy not a boundary',
  '',
]);

Json _turn() => {
  'message': _one([
    'Good.',
    ' Here is a check. ',
    "HERE'S A CHECK:!",
    'Right! That may be a guess. Go on.',
    'You picked it from the options.',
    'Dobrze. Zgadłeś?\nDalej.',
  ]),
  'check': _one<Object?>([
    null,
    null,
    {'question': ' ', 'concept': 'a'},
    {
      'question': _question(),
      'concept': _one(['a', ' A ', 'b', '']),
    },
    {'question': _question()},
  ]),
  'check_result': _one<Object?>([
    null,
    {
      'passed': true,
      'feedback': _one(['Right: a.', '']),
    },
    {
      'passed': false,
      'feedback': _one(['Not yet.', ' ']),
    },
    {'passed': true},
  ]),
  'questions': _one<Object?>([
    <Object?>[],
    null,
    [_question(), _question()],
  ]),
  'choices': _one<Object?>([
    <Object?>[],
    null,
    [
      ['a', 'b', 'c'],
    ],
    [
      ['a', 'b', 'c'],
      <Object?>[],
    ],
  ]),
  'card_done': _random.nextBool(),
  'concepts_mastered': _one<Object?>([
    <Object?>[],
    ['a'],
  ]),
};

List<Object?> _steps() {
  var at = 0.0;
  return [
    for (var left = 14; left > 0; left--)
      () {
        at += _random.nextInt(200) + 0.5;
        return switch (_random.nextInt(12)) {
          < 6 => [at, 'turn', _turn()],
          < 9 => [
            at,
            'reply',
            _one([
              'A: zażółć (picked option) ',
              'Q: x\nA: b (picked option)\nmore',
              'A: b (picked option) or not',
              'an answer that I typed myself',
            ]),
          ],
          9 => [at, 'done', null],
          10 => [
            at,
            _one(['set', 'reopen']),
            [
              _one(['c0', 'c1', 'x']),
              _random.nextBool(),
            ],
          ],
          _ => [at, 'card', 'c${_random.nextInt(3)}'],
        };
      }(),
  ];
}

List<Object?> _state(Conversation talk) {
  final check = talk.check;
  return [
    [check.isOpen, check.passed, check.failed, check.mark, check.attempt],
    check.concept,
    [talk.cardId, talk.isCardDone, talk.isStopped, talk.isFollowUp],
    [
      [...talk.cards],
      [...talk.cardsDone],
      [...talk.notes],
    ],
    [...talk.messages],
    talk.clock.snapshot(),
  ];
}

List<Object?> _repaired(
  Object? Function(Json, Json, CheckState) how,
  Json turn,
  CheckState check,
) {
  final logged = {...turn};
  final message = <String, Object?>{
    'text': turn['message'],
    for (final key in ['check', 'check_result', 'questions', 'choices'])
      key: turn[key],
  };
  return [how(logged, message, check), logged, message];
}

Object? _step(Conversation talk, List<Object?> step) {
  final at = step[0]! as double;
  final value = step[2];
  final check = talk.check;
  switch (step[1]) {
    case 'turn':
      final turn = value! as Json;
      final result = turn['check_result'] as Json?;
      final made = TutorTurn(
        message: 'm',
        questions: const ['q'],
        check: const {'question': 'q'},
        checkResult: result,
      );
      final said = <Object?>[
        isLatePass(result, check),
        [
          for (final how in [endOnPass, refuseTap, repairWeak])
            _repaired(how, turn, check),
        ],
        [
          for (final backend in Backend.values)
            for (final isTap in [true, false])
              if (endedOnPass(made, backend, check, isTap: isTap)
                  case final end)
                [end.isCardDone, end.check == null, end.questions.length],
        ],
        [for (final backend in Backend.values) mayEnd(backend, check)],
      ];
      talk.clock.tutorMessage(at);
      return [...said, talk.applyChecks(turn, at)];
    case 'reply':
      final text = value! as String;
      talk.clock.userReply(at, text, isLowEffort: false);
      return [isTapped(text), isRestate(text)];
    case 'done':
      return talk.markCardDone();
    case 'set':
      final [card as String, isDone as bool] = value! as List<Object?>;
      talk.setDone(card, isDone: isDone);
      return null;
    case 'reopen':
      talk.reopen(at);
      return null;
  }
  return talk.switchCard(value! as String, 'front of $value');
}

/// What a model server may answer, one after the other.
final List<(int, Json)> _answers = [
  (200, _chat('{"a": "zażółć"}')),
  (200, _chat('[1]')),
  (200, _chat('no json')),
  (200, {'message': <String, Object?>{}, 'choices': <Object?>[]}),
  (500, {'error': 'broken'}),
];

Json _chat(String text) => {
  'message': {'content': text},
  'choices': [
    {
      'message': {'content': text},
    },
  ],
};

void main() {
  test('checks, taps and weak turns are as in Python', () async {
    final folder = Directory.systemTemp.createTempSync('tutor_weak');
    addTearDown(() => folder.deleteSync(recursive: true));
    final transcript = File('${folder.path}/one.jsonl')
      ..writeAsStringSync(
        [
          '{"type": "tutor", "backend": "local"}',
          '{"type": "start", "card": "a"}',
          '{"type": "tutor", "backend": "claude"}',
          'junk',
          '[1]',
          '{"type": "next_card", "card": "b"}',
          '{"type": "tutor", "backend": "local"}',
          '{"type": "next_card", "card": ""}',
        ].join('\n'),
      );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final heard = <Object?>[];
    var asks = 0;
    server.listen((request) async {
      final body = await utf8.decodeStream(request);
      final path = request.uri.path;
      heard.add([request.method, path, if (body.isNotEmpty) jsonDecode(body)]);
      final answer = request.response;
      if (path.endsWith('/health')) {
        answer.statusCode = 404;
      } else if (path.endsWith('/api/tags')) {
        answer.write(
          jsonEncode({
            'models': [
              {'name': localModelName},
            ],
          }),
        );
      } else {
        final (status, said) = _answers[asks++ % _answers.length];
        answer
          ..statusCode = status
          ..write(jsonEncode(said));
      }
      await answer.close();
    });
    final url = 'http://127.0.0.1:${server.port}';
    final talks = [for (var left = 150; left > 0; left--) _steps()];
    final python =
        (await askPython('weak_twin.py', {
              'server': url,
              'talks': talks,
              'transcript': transcript.path,
              'asks': _answers.length,
            }))!
            as Json;
    final heardPython = [...heard];
    heard.clear();
    asks = 0;

    final theirs = python['talks']! as List<Object?>;
    for (final (at, steps) in talks.indexed) {
      final talk = Conversation(
        sessionId: 's',
        cardId: 'c0',
        clock: EngagementClock(),
      );
      final ours = [
        for (final step in steps)
          [_step(talk, step! as List<Object?>), _state(talk)],
      ];
      expect(jsonDecode(jsonEncode(ours)), theirs[at], reason: '$steps');
    }
    Set<String> cards(File file) => localCards(file, warn: printOnFailure);
    expect(cards(transcript), python['cards']);
    expect(cards(File('${transcript.path}/no')), python['none']);
    expect([
      newCase,
      tapRefused,
      askDropped,
      ...tapNotes(isTap: true),
      ...tapNotes(isTap: true, isCheckOpen: false),
      ...tapNotes(isTap: false),
      weakRules,
      recapHead,
      canaryAsk,
    ], python['texts']);

    const form = {'type': 'object'};
    final local = LocalModel(
      environment: {'TUTOR_LOCAL_MODEL_URL': '$url/'},
      warn: printOnFailure,
    );
    final phone = LocalModel(
      environment: {'PHONE_MODEL_URL': '$url/phone/'},
      warn: (text) => expect(text, isNot(contains(url))),
    );
    expect([
      await local.isReady(),
      for (final _ in _answers)
        await local.chat('rules', [
          (role: 'user', text: 'zażółć'),
          (role: 'assistant', text: 'a'),
        ], form),
    ], python['local']);
    expect([
      await phone.isReady(),
      for (final _ in _answers) await phone.ask('rules', 'q', form),
      await phone.ask('r' * 6500, 'q', form),
    ], python['phone']);
    expect(heard, heardPython);
  });
}
