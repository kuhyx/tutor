/// A conversation against a made-up Claude program.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:claude_agent/claude_agent.dart';
import 'package:gatelock/gatelock.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/file_mode.dart';
import 'package:tutor_server/src/model_fault.dart';
import 'package:tutor_server/src/model_host.dart';
import 'package:tutor_server/src/model_login.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/store.dart';

void main() {
  late Directory folder;
  late String program;
  late ModelHost host;
  late int toasts;
  var isStopping = false;
  setUp(() {
    isStopping = false;
    toasts = 0;
    folder = Directory.systemTemp.createTempSync('tutor_session');
    program = '${folder.path}/claude';
    final fake = File('../claude_agent/test/fake_claude.py').absolute.path;
    File(program)
        .writeAsStringSync('#!/bin/sh\nexec /usr/bin/python3 "$fake" "\$@"\n');
    makeExecutable(File(program));
    host = ModelHost(
      faults: ModelFaults(
        warn: printOnFailure,
        toast: () async => toasts++,
        isStopping: () => isStopping,
        reporter: ErrorReporter(
          app: 'tutor',
          repo: 'kuhyx/tutor',
          spool: '${folder.path}/spool',
          warn: printOnFailure,
        ),
      ),
      outages: Outages(
        OutageLog(folder, warn: printOnFailure),
        now: () => 1000,
        warn: printOnFailure,
      ),
      warn: printOnFailure,
    );
  });
  tearDown(() => folder.deleteSync(recursive: true));

  TutorSession open({String mode = '', Duration? patience}) {
    final made = TutorSession(
      ClaudeOptions(
        program: program,
        folder: folder.path,
        systemPrompt: 'be kind',
        environment: {'FAKE_MODE': mode},
      ),
      host,
      patience: patience ?? const Duration(seconds: 30),
    );
    addTearDown(made.close);
    return made;
  }

  List<Object?> filed() {
    final file = File('${folder.path}/spool/tutor.jsonl');
    if (!file.existsSync()) return [];
    return [
      for (final line in file.readAsLinesSync())
        if (jsonDecode(line) case final Json entry)
          '${entry['kind']}: ${entry['error']}',
    ];
  }

  test('questions are asked one after the other', () async {
    final session = open();
    final replies = await [
      for (final text in ['one', 'two', 'three']) session.askRaw(text),
    ].wait;
    expect(
      [for (final one in replies) one.text],
      ['"one"', '"two"', '"three"'],
    );
    expect(session.lastInit['turn'], 3);
    expect(session.backend, Backend.claude);
    await session.close();
    expect(session.restarts, 1);
    expect(filed(), isEmpty);
  });

  test('a program that ended before the prompt is replaced in time', () async {
    final session = open();
    await session.askRaw('answer and end');
    await Future<void>.delayed(const Duration(seconds: 1));
    final again = await session.askRaw('next');
    expect(again.text, allOf(contains('SENT:'), contains('answer and end')));
    expect(session.restarts, 0);
    expect(filed(), isEmpty);
  });

  test('who waits hears at once that the program broke', () async {
    final session = open();
    final first = session.askRaw('end badly');
    final second = session.askRaw('two');
    await expectLater(first, throwsA(isA<ClaudeExit>()));
    await expectLater(second, throwsA(isA<ClaudeExit>()));
    expect(session.restarts, 1);
    expect(filed(), [contains('exit code 7')]);
    expect((await session.askRaw('back')).text, '"back"');
  });

  test('an outage is recorded and not filed', () async {
    final session = open();
    await expectLater(
      session.askRaw('error and end'),
      throwsA(isA<ClaudeUnavailable>()),
    );
    expect(host.outages.log.all(), hasLength(1));
    expect(filed(), isEmpty);
  });

  test('a sandbox that does not start is filed once', () async {
    final session = open(mode: 'dies');
    host.faults.stderrLine('tutor_model_netfence: not loaded ');
    for (var tries = 0; tries < 2; tries++) {
      await expectLater(session.askRaw('hi'), throwsA(isA<ClaudeExit>()));
    }
    expect(toasts, 1);
    expect(filed(), [
      'model.sandbox: SandboxStartError: tutor_model_netfence: not loaded',
    ]);
  });

  test('no fault while the PC stops, nor of a free model', () {
    isStopping = true;
    host.faults.failed(const SessionError('killed'));
    isStopping = false;
    onBackend(isFree: true, () {
      host.faults.failed(const SessionError('x $schemaMark'));
    });
    expect(filed(), isEmpty);
    host.faults.failed(const SessionError('bad\nsecond line'));
    expect(filed(), ['model.error: SessionError: bad']);
  });

  test('a reply that is no turn', () async {
    final session = open();
    await expectLater(
      session.ask('hi'),
      throwsA(
        isA<SessionError>().having((e) => e.message, 'why', contains('object')),
      ),
    );
    expect((await session.askRaw('on')).text, '"on"');
  });

  test('a turn has an end', () async {
    final session = open(
      mode: 'stays',
      patience: const Duration(milliseconds: 1),
    );
    await expectLater(session.askRaw('x'), throwsA(isA<TimeoutException>()));
  });

  group('login', () {
    late Directory home;
    setUp(() => home = Directory('${folder.path}/box/home'));
    final now = DateTime.fromMillisecondsSinceEpoch(1000000000);

    void login(int end) => File('${folder.path}/.credentials.json')
        .writeAsStringSync(
          jsonEncode({
            'claudeAiOauth': {
              'accessToken': 'a$end',
              'refreshToken': 'secret',
              'expiresAt': end,
            },
            'mcpOAuth': 'secret',
          }),
        );

    ClaudeLogin copier(Future<void> Function() refresh) => ClaudeLogin(
      home,
      environment: {'HOME': '/none', 'CLAUDE_CONFIG_DIR': folder.path},
      warn: printOnFailure,
      refresh: refresh,
      clock: () => now,
    );

    test('only the access token is copied, and nobody else reads it', () async {
      login(2000000000);
      await copier(() async => fail('it is fresh')).ensure();
      final made = File('${home.path}/.claude/.credentials.json');
      expect(jsonDecode(made.readAsStringSync()), {
        'claudeAiOauth': {
          'accessToken': 'a2000000000',
          'expiresAt': 2000000000,
        },
      });
      expect(made.statSync().modeString(), 'rw-------');
    });

    test('one that is about to end is renewed first', () async {
      login(1000000001);
      await copier(() async => login(2000000000)).ensure();
      final made = File('${home.path}/.claude/.credentials.json');
      expect(made.readAsStringSync(), contains('a2000000000'));
    });

    test('without a login nothing is written', () async {
      await copier(() async => fail('nothing to renew')).ensure();
      expect(home.existsSync(), isFalse);
    });
  });
}
