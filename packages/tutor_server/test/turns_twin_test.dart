/// The messages of a turn: the trace, the outages and the memory, compared
/// with Python on the same made-up turns.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:claude_agent/claude_agent.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/revive.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/trace.dart';

import 'twin.dart';

final _random = Random(7);

T _one<T>(List<T> from) => from[_random.nextInt(from.length)];

String _text() => _one([
  '',
  'zażółć 🦊 gęślą',
  'a  b\n\tc',
  '🦊' * 90,
  'word ' * 50,
  'x' * 3900,
  'é${'🦊' * 2500}',
]);

Json _stream(Json event, {String? parent}) => {
  'type': 'stream_event',
  'uuid': 'u',
  'session_id': 's',
  'event': event,
  'parent_tool_use_id': ?parent,
};

Json _start(Json block, int index) => _stream({
  'type': 'content_block_start',
  'index': index,
  'content_block': block,
});

Json _delta(Json delta, int index) =>
    _stream({'type': 'content_block_delta', 'index': index, 'delta': delta});

Json _assistant(List<Json> blocks, {String? error, String? parent}) => {
  'type': 'assistant',
  'message': {'model': 'm', 'content': blocks},
  'parent_tool_use_id': parent,
  'error': ?error,
};

Json _tool() => {
  'type': 'tool_use',
  'id': 't',
  'name': _one(['WebSearch', 'Bash', 'Other', 'StructuredOutput']),
  'input': _one<Json>([
    {'query': 'what  is\n${_text()}'},
    {'n': 3, 'command': _text()},
    {'query': 4, 'other': _text()},
    {},
  ]),
};

Iterable<Json> _answer() sync* {
  final index = _random.nextInt(3);
  yield _start({'type': 'tool_use', 'name': 'StructuredOutput'}, index);
  final whole = jsonEncode({
    'images': _one<Object>([<Object>[], <Object>[], 'fox']),
    'diagram': null,
    'message': _text(),
  });
  // Cut between characters: half an emoji never comes alone.
  final runes = whole.runes.toList();
  for (var at = 0; at < runes.length && at < 600;) {
    final end = min(at + 1 + _random.nextInt(60), runes.length);
    yield _delta({
      'type': 'input_json_delta',
      'partial_json': String.fromCharCodes(runes, at, end),
    }, _one([index, index, index, 9]));
    at = end;
  }
}

Iterable<Json> _thought() sync* {
  yield _start({'type': 'thinking'}, 0);
  for (var left = _random.nextInt(4); left > 0; left--) {
    yield _delta({'type': 'thinking_delta', 'thinking': _text()}, 0);
  }
}

Json _result() => {
  'type': 'result',
  'subtype': 'success',
  'duration_ms': 1,
  'duration_api_ms': 1,
  'is_error': _random.nextInt(4) > 0,
  'num_turns': 1,
  'session_id': 's',
  'result': _one([
    null,
    'fine',
    'Claude Code can’t use your Claude subscription',
    'a Payment is past due',
  ]),
  'api_error_status': _one([null, null, 400, 429, 500, 529]),
  'terminal_reason': _one([null, 'api_error', 'other']),
};

Json _limit() => {
  'type': 'rate_limit_event',
  'uuid': 'u',
  'session_id': 's',
  'rate_limit_info': {
    'status': _one(['rejected', 'allowed', 'allowed_warning']),
    'resetsAt': _one([null, 1700000000]),
  },
};

List<Json> _turn() => [
  for (var left = _random.nextInt(9); left > 0; left--)
    ...switch (_random.nextInt(7)) {
      0 => _thought(),
      1 => _answer(),
      2 => [
        _assistant([_tool(), _tool()]),
      ],
      3 => [
        _assistant([
          {'type': 'thinking', 'thinking': _text(), 'signature': ''},
          {'type': 'text', 'text': 'hi'},
        ], parent: _one([null, null, 'p'])),
      ],
      4 => [
        _assistant(
          [],
          error: _one(['server_error', 'rate_limit', 'other', 'billing_error']),
        ),
      ],
      5 => [_limit()],
      _ => [
        for (var more = 12; more > 0; more--) _assistant([_tool()]),
      ],
    },
  if (_random.nextInt(8) > 0) _result(),
];

void main() {
  test('turns are read as in Python', () async {
    final turns = [for (var left = 300; left > 0; left--) _turn()];
    final talk = [
      for (var left = 40; left > 0; left--)
        [
          _one<Object>([
            _text(),
            [
              {'type': 'text', 'text': _text()},
              {'type': 'image', 'source': <String, Object?>{}},
              {'type': 'text'},
            ],
          ]),
          _one([null, 'yes', _text()]),
          _random.nextInt(3) == 0,
        ],
    ];
    final lines = [for (var at = 0; at < 30; at++) 'line $at \t\u00a0\n'];
    final python =
        (await askPython('turns_twin.py', {
              'turns': turns,
              'talk': talk,
              'lines': lines,
            }))!
            as Json;
    for (final (at, turn) in turns.indexed) {
      final trace = Trace(warn: printOnFailure);
      final down = outageOf(turn);
      expect(
        {
          'grown': [
            for (final message in turn)
              [trace.feed(message), trace.draft, trace.draftEpoch],
          ],
          'steps': trace.steps,
          'down': down == null ? null : ['$down', down.fields],
        },
        (python['turns']! as List)[at],
        reason: 'turn $at',
      );
    }
    final memory = SessionMemory();
    final led = <Object>[];
    for (final [prompt!, reply, lost] in talk) {
      memory.isLost = memory.isLost || lost! as bool;
      led.add(memory.lead(prompt));
      if (reply is String) memory.answered(prompt, reply);
    }
    expect(led, python['led']);
    final tail = StderrTail();
    lines.forEach(tail.add);
    expect([tail.take(), tail.take()], python['tail']);
  });

  group('outages', () {
    late Directory folder;
    late Outages outages;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('tutor_outage');
      outages = Outages(
        OutageLog(folder, warn: printOnFailure),
        now: () => 1000,
        warn: printOnFailure,
      );
    });
    tearDown(() => folder.deleteSync(recursive: true));

    Future<int> triesOf(String reason, {int failures = 9}) async {
      var tries = 0;
      try {
        await outages.retrying(() async {
          if (tries++ < failures) throw ClaudeUnavailable(reason);
        });
      } on ClaudeUnavailable catch (error) {
        printOnFailure('$error');
        expect(error.resetsAt, 1900);
      }
      return tries;
    }

    test('an overload gets one more try, a rate limit none', () async {
      expect(await triesOf('overloaded', failures: 1), 2);
      expect(outages.log.all(), isEmpty);
      expect(await triesOf('overloaded'), 2);
      expect(await triesOf('rate_limit'), 1);
      expect(outages.log.all(), hasLength(2));
      await expectLater(
        outages.ensureAvailable(),
        throwsA(isA<ClaudeUnavailable>()),
      );
    });

    test('an outage that ended the program is no lost program', () async {
      var tries = 0;
      await expectLater(
        outages.retrying<void>(() async {
          throw tries++ == 0
              ? const ClaudeUnavailable('overloaded')
              : const ClaudeGone('it does not read');
        }),
        throwsA(
          isA<ClaudeUnavailable>()
              .having((e) => e.reason, 'reason', 'overloaded')
              .having((e) => e.resetsAt, 'until', 1900),
        ),
      );
      expect(tries, 2);
      expect(outages.log.all(), hasLength(1));
    });

    test('a program that ended on an outage', () {
      final ended = ClaudeExit(1, result: {'api_error_status': 529});
      expect(
        outages.fromExit(ended),
        isA<ClaudeUnavailable>().having((e) => e.resetsAt, 'until', 1900),
      );
      final ours = ClaudeExit(1, result: {'api_error_status': 400});
      expect(outages.fromExit(ours), same(ours));
      final bare = ClaudeExit(1);
      expect(outages.fromExit(bare), same(bare));
      expect(outages.log.all(), hasLength(1));
    });

    test('a free model records none', () async {
      await onBackend(isFree: true, () async {
        await Future<void>.delayed(Duration.zero);
        expect(isFreeBackend, isTrue);
        expect(
          outages.record(const ClaudeUnavailable('network')).resetsAt,
          null,
        );
      });
      expect(isFreeBackend, isFalse);
      expect(outages.log.all(), isEmpty);
    });
  });
}
