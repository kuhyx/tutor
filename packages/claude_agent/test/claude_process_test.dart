/// The client against a made-up program that speaks the same JSON lines.
library;

import 'dart:convert';
import 'dart:io';

import 'package:claude_agent/claude_agent.dart';
import 'package:test/test.dart';

void main() {
  late Directory folder;
  late String program;
  final stderr = <String>[];
  setUp(() {
    stderr.clear();
    folder = Directory.systemTemp.createTempSync('claude_agent');
    program = '${folder.path}/claude';
    final fake = File('test/fake_claude.py').absolute.path;
    File(program)
        .writeAsStringSync('#!/bin/sh\nexec /usr/bin/python3 "$fake" "\$@"\n');
    Process.runSync('chmod', ['755', program]);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  ClaudeOptions options({
    String mode = '',
    Map<String, ClaudeHook> hooks = const {},
  }) => ClaudeOptions(
    program: program,
    folder: folder.path,
    systemPrompt: '--be kind',
    environment: {'FAKE_MODE': mode},
    hooks: hooks,
    onStderr: stderr.add,
  );

  Future<ClaudeProcess> start({
    String mode = '',
    Map<String, ClaudeHook> hooks = const {},
  }) async {
    final made = await ClaudeProcess.start(options(mode: mode, hooks: hooks));
    addTearDown(made.close);
    return made;
  }

  Future<List<ClaudeMessage>> ask(ClaudeProcess claude, Object content) async {
    await claude.send(content);
    return await claude.turn().toList();
  }

  test('turns of one conversation, as text and as blocks', () async {
    final claude = await start();
    final first = await ask(claude, 'zażółć\n"gęślą"');
    expect([for (final one in first) one['type']], ['system', 'result']);
    expect(jsonDecode('${first.last['result']}'), 'zażółć\n"gęślą"');
    final blocks = [
      {'type': 'text', 'text': 'look'},
    ];
    final second = await ask(claude, blocks);
    expect(second.first['turn'], 2);
    expect(jsonDecode('${second.last['result']}'), blocks);
  });

  test('the environment, the folder and the arguments', () async {
    final said = (await ask(await start(mode: 'x'), 'env')).last;
    final env = jsonDecode('${said['result']}') as Map<String, Object?>;
    expect(env['FAKE_MODE'], 'x');
    expect(env['PWD'], folder.path);
    expect(env['PATH'], Platform.environment['PATH']);
    expect(said['cwd'], folder.resolveSymbolicLinksSync());
    expect(said['argv'], options().arguments);
    expect(
      options().environmentFrom({'CLAUDECODE': '1', 'A': 'b'}),
      isNot(contains('CLAUDECODE')),
    );
  });

  test('hooks are announced and answered, also those that fail', () async {
    final seen = <Object?>[];
    final claude = await start(
      hooks: {
        'PreToolUse': (input) async {
          seen.add(input['tool_name']);
          return {'decision': 'block'};
        },
        'UserPromptSubmit': (_) async => throw const FormatException('oops'),
      },
    );
    final hello = jsonDecode('${(await ask(claude, 'hello')).last['result']}');
    expect((hello as Map)['request'], {
      'subtype': 'initialize',
      'hooks': {
        'PreToolUse': [
          {
            'matcher': null,
            'hookCallbackIds': ['hook_0'],
          },
        ],
        'UserPromptSubmit': [
          {
            'matcher': null,
            'hookCallbackIds': ['hook_1'],
          },
        ],
      },
    });
    final said =
        jsonDecode('${(await ask(claude, 'hooks')).last['result']}') as List;
    expect(said, [
      {
        'subtype': 'success',
        'response': {'decision': 'block'},
        'request_id': 'c_hook_0',
      },
      {
        'subtype': 'error',
        'error': 'FormatException: oops',
        'request_id': 'c_hook_1',
      },
      {'subtype': 'error', 'error': 'No such hook', 'request_id': 'c_hook_9'},
      {
        'subtype': 'error',
        'error': 'Unsupported request: mcp_message',
        'request_id': 'm',
      },
    ]);
    expect(seen, ['hook_0']);
  });

  test('a program that fails on an answer tells the answer', () async {
    final claude = await start();
    await claude.send('error and end');
    await expectLater(
      claude.turn().drain<void>(),
      completes,
      reason: 'the result itself comes first',
    );
    await expectLater(
      claude.turn().drain<void>(),
      throwsA(
        isA<ClaudeExit>()
            .having((e) => e.code, 'code', 1)
            .having((e) => e.result?['api_error_status'], 'status', 529)
            .having((e) => '$e', 'text', contains('API Error: 529')),
      ),
    );
  });

  test('a program that ends in a turn', () async {
    expect(await ask(await start(), 'end well'), hasLength(1));
    expect(await ask(await start(), 'cut'), hasLength(1));
    await expectLater(
      ask(await start(), 'end badly'),
      throwsA(
        isA<ClaudeExit>()
            .having((e) => e.code, 'code', 7)
            .having((e) => e.result, 'result', null),
      ),
    );
    await expectLater(
      ask(await start(), 'broken'),
      throwsA(isA<ClaudeError>().having((e) => '$e', 'text', contains('JSON'))),
    );
  });

  test('a program that ended between two turns has read nothing', () async {
    final claude = await start();
    expect((await ask(claude, 'answer and end')).last['result'], 'bye');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await expectLater(claude.send('more'), throwsA(isA<ClaudeGone>()));
    await expectLater(claude.send('more'), throwsA(isA<ClaudeGone>()));
  });

  test('a program that ends before it reads says how it ended', () async {
    // Whether the first write meets an open pipe is a matter of luck.
    File(program).writeAsStringSync('#!/bin/true\n');
    for (var tries = 0; tries < 40; tries++) {
      if (tries == 20) File(program).writeAsStringSync('#!/bin/false\n');
      await expectLater(
        start(),
        throwsA(
          tries < 20
              ? isA<ClaudeError>().having(
                  (e) => '$e',
                  'text',
                  contains('ready'),
                )
              : isA<ClaudeExit>().having((e) => e.code, 'code', 1),
        ),
      );
    }
  });

  test('a start that fails', () async {
    await expectLater(
      start(mode: 'dies'),
      throwsA(isA<ClaudeExit>().having((e) => e.code, 'code', 3)),
    );
    expect(stderr, contains('sandbox: no'));
    await expectLater(
      start(mode: 'refuses'),
      throwsA(
        isA<ClaudeError>().having((e) => '$e', 'text', 'no such hook event'),
      ),
    );
    await expectLater(
      ClaudeProcess.start(
        ClaudeOptions(
          program: '${folder.path}/none',
          folder: folder.path,
          systemPrompt: '',
        ),
      ),
      throwsA(isA<ClaudeError>()),
    );
  });

  test('the exit code is told, also when the input closed first', () async {
    File(program).writeAsStringSync('#!/bin/sh\nexec <&-\nsleep 1\nexit 3\n');
    await expectLater(
      start(),
      throwsA(isA<ClaudeExit>().having((e) => e.code, 'code', 3)),
    );
  });

  test('a program that stays is ended', () async {
    final claude = await ClaudeProcess.start(options(mode: 'stays'));
    await claude.close();
    expect(stderr, contains(contains('SIGTERM')));
    await expectLater(claude.send('more'), throwsA(isA<ClaudeGone>()));
  });

  test('the text of an error', () {
    String text(ClaudeMessage result) => ClaudeExit.errorText(result);
    expect(
      text({
        'errors': [' ', 'a', null, 'b'],
      }),
      'a; b',
    );
    expect(text({'subtype': 'success', 'result': ' API Error '}), 'API Error');
    expect(
      text({'subtype': 'error_max_turns', 'result': ''}),
      'error_max_turns',
    );
    expect(text({'api_error_status': 500}), 'API status 500');
  });
}
