/// The local model in the place of Claude, and the single model calls.
library;

import 'dart:convert';
import 'dart:io';

import 'package:claude_agent/claude_agent.dart';
import 'package:gatelock/gatelock.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/claude_setup.dart';
import 'package:tutor_server/src/file_mode.dart';
import 'package:tutor_server/src/local_model.dart';
import 'package:tutor_server/src/local_session.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/model_fault.dart';
import 'package:tutor_server/src/model_host.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/phone_model.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/store.dart';

/// Answers what the test says, and keeps what it was asked.
class _Local extends LocalModel {
  new() : super(environment: const {}, warn: printOnFailure);

  Json? answer = {'message': 'local', 'card_done': true};
  final heard = <List<Said>>[];

  @override
  Future<Json?> chat(String system, List<Said> said, Json schema) async {
    heard.add(said);
    return answer;
  }
}

void main() {
  late Directory folder;
  late String program;
  late ModelHost host;
  late _Local local;
  var now = 1000.0;
  setUp(() {
    now = 1000;
    local = _Local();
    folder = Directory.systemTemp.createTempSync('tutor_local');
    program = '${folder.path}/claude';
    final fake = File('../claude_agent/test/fake_claude.py').absolute.path;
    File(program)
        .writeAsStringSync('#!/bin/sh\nexec /usr/bin/python3 "$fake" "\$@"\n');
    makeExecutable(File(program));
    host = ModelHost(
      faults: ModelFaults(
        warn: printOnFailure,
        toast: () async {},
        isStopping: () => false,
        reporter: ErrorReporter(
          app: 'tutor',
          repo: 'kuhyx/tutor',
          spool: '${folder.path}/spool',
          warn: printOnFailure,
        ),
      ),
      outages: Outages(
        OutageLog(folder, warn: printOnFailure),
        now: () => now,
        warn: printOnFailure,
      ),
      warn: printOnFailure,
    );
  });
  tearDown(() => folder.deleteSync(recursive: true));

  final isAway = throwsA(isA<ClaudeUnavailable>());

  group('a session', () {
    late FallbackSession session;
    setUp(() {
      session = FallbackSession(
        ClaudeOptions(
          program: program,
          folder: folder.path,
          systemPrompt: 'be kind',
        ),
        host,
        local: local,
      );
    });
    tearDown(() => session.close());

    test('goes on with the local model, and Claude hears of it', () async {
      expect((await session.askRaw('one')).text, '"one"');
      expect(session.backend, Backend.claude);

      final reply = await session.askRaw('error and end');
      expect(reply.structured, {
        'message': 'local',
        'card_done': false,
        'concepts_mastered': <Object?>[],
        'card_edits': <Object?>[],
      });
      expect(session.backend, Backend.local);
      expect(local.heard.single, [
        (role: 'user', text: 'one'),
        (role: 'assistant', text: '"one"'),
        (role: 'user', text: 'error and end'),
      ]);

      // While the outage lasts no program is asked.
      final restarts = session.restarts;
      await session.askRaw('two');
      expect(local.heard, hasLength(2));
      expect(session.restarts, restarts);

      now += 1000000;
      final back = jsonDecode((await session.askRaw('three')).text) as String;
      expect(back, contains(recapHead));
      expect(back, contains('user: two\n\nassistant: {"message": "local"'));
      expect(back, isNot(contains('user: one')));
      expect(back, endsWith('follows.]\n\nthree'));
      expect((await session.askRaw('four')).text, '"four"');
    });

    test('a prompt of blocks gets the recap as a block', () async {
      await session.askRaw('error and end');
      now += 1000000;
      final blocks = [
        {'type': 'text', 'text': 'look'},
      ];
      final said = jsonDecode((await session.askRaw(blocks)).text) as List;
      expect(said, hasLength(2));
      expect(said.last, blocks.single);
    });

    test('without a local model the outage shows', () async {
      local.answer = null;
      await expectLater(session.askRaw('error and end'), isAway);
      await expectLater(session.askRaw('two'), isAway);
    });

    test('a free model goes past the outage of Claude', () async {
      host.outages.record(const ClaudeUnavailable('rate_limit'));
      await onBackend(isFree: true, () async {
        expect((await session.askRaw('free')).text, '"free"');
      });
      expect(session.backend, Backend.free);
      expect(local.heard, isEmpty);
    });
  });

  group('a single call', () {
    late ModelCalls calls;
    setUp(() {
      calls = ModelCalls(
        setup: ClaudeSetup(
          environment: {
            'TUTOR_MODEL_CLI': program,
            'TUTOR_DATA': folder.path,
            'HOME': folder.path,
          },
          sandbox: '/none',
          warn: printOnFailure,
        ),
        host: host,
        local: local,
      );
    });
    final form = objectForm({'a': listForm(textForm)});
    Matcher refused(RequestCode code) =>
        throwsA(isA<RequestError>().having((e) => e.code, 'code', code));

    test('gives the object that the model wrote as text', () async {
      // What the made-up program says is the JSON of what it was told.
      final found = await calls.draft('rules', 'hello', form);
      expect(found['type'], 'control_request');
      await expectLater(
        calls.repeat('rules', 'a text', form),
        refused(RequestCode.modelError),
      );
      await expectLater(
        calls.outline('rules', 'answer and end', form),
        refused(RequestCode.modelError),
      );
      await expectLater(
        calls.ask('rules', 'end badly', form),
        refused(RequestCode.modelError),
      );
    });

    test('asks the local model while Claude is away', () async {
      final (found, by) = await calls.askOrLocal('rules', 'hello', form);
      expect(found['type'], 'control_request');
      expect(by, isNull);
      expect(await calls.askOrLocal('rules', 'error and end', form), (
        local.answer,
        localModelName,
      ));
      await expectLater(
        calls.ask('rules', 'error and end', form),
        throwsA(
          isA<RequestError>()
              .having((e) => e.code, 'code', RequestCode.claudeUnavailable)
              .having((e) => e.outage?.reason, 'reason', 'overloaded'),
        ),
      );
      local.answer = null;
      await expectLater(calls.askOrLocal('rules', 'hello', form), isAway);
      now += 1000000;
      await expectLater(
        calls.askOrLocal('rules', 'error and end', form),
        refused(RequestCode.claudeUnavailable),
      );
      await expectLater(calls.askOrLocal('rules', 'a text', form), isAway);
    });
  });
}
