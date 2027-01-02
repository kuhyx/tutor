/// The post-mortem of a unit, from the trial run to the approved cards, gives
/// the same answers, prompts, tasks and files as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/coach/coach_program.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/lessons.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/postmortem/analysis.dart';
import 'package:tutor_server/src/postmortem/applier.dart';
import 'package:tutor_server/src/postmortem/approved.dart';
import 'package:tutor_server/src/postmortem/evidence.dart';
import 'package:tutor_server/src/postmortem/pm_files.dart';
import 'package:tutor_server/src/postmortem/pm_progress.dart';
import 'package:tutor_server/src/postmortem/postmortem_watch.dart';
import 'package:tutor_server/src/postmortem/report.dart';
import 'package:tutor_server/src/postmortem/shown.dart';
import 'package:tutor_server/src/postmortem/task_queue.dart';
import 'package:tutor_server/src/postmortem/trial.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/signed_doc.dart';
import 'package:tutor_server/src/store.dart';

import 'fake_curriculum.dart';
import 'subjects.dart';
import 'twin.dart';

const double _now = 1800090000;
const _unit = 'prefix-sums';
const _steps = [
  'ask', 'measure', 'prompt', 'wish', 'ask', 'work', 'ask', //
  'work', 'ask', 'tick', 'tick', 'retry', 'todo', 'tick', 'tick', 'apply', //
  'apply', 'force',
];

class _Coach extends CoachProgram {
  new() : super(Directory(''), warn: printOnFailure);

  @override
  Future<Object?> call(
    String name, [
    Json given = const {},
    AskModel? model,
  ]) async => '# $name żółw';
}

/// The Dart side of one scenario.
class _Side {
  new(this.home, this.key, this.replies);

  final Directory home;
  final File key;

  /// The calls of the model in Python: its answers are used again.
  final List<Object?> replies;

  final List<Object?> calls = [];
  final List<Object?> shown = [];
  final List<Object?> posted = [];
  final List<Object?> ran = [];
  bool isTodoUp = false;

  Directory get data => Directory('${home.path}/data');
  Directory get guard => Directory('${home.path}/guard');

  late final Curriculum _all = fakeCurriculum(
    data,
    key: key,
    model: _model,
    clock: () => (_now * 1000).truncate(),
    phase: File('${guard.path}/theory_phase.json'),
  );
  late final _docs = SignedDocs(keyFile: key, warn: printOnFailure);
  late final _files = PostmortemFiles(
    root: Directory('${data.path}/postmortems'),
    guard: guard,
  );
  late final _reports = Reports(_files, _docs);
  late final _applier = Applier(CardEditor(_all), Store(data));
  late final _analyst = Analyst(
    _all,
    data: data,
    evidence: Evidence(
      ReworkHistory(
        guard: guard,
        sessions: Directory('${data.path}/lc_sessions'),
        warn: printOnFailure,
      ),
      keyFile: key,
    ),
    lessons: Lessons(_files.root, _docs),
    coach: _Coach(),
  );
  late final _watch = PostmortemWatch(
    analyst: _analyst,
    applier: _applier,
    reports: _reports,
    progress: PostmortemProgress(
      _files.progress,
      notify: (title, text, {isBad = false}) async =>
          shown.add([title, text, if (isBad) 'critical' else 'normal']),
      warn: printOnFailure,
    ),
    tasks: TaskQueue(
      _files.tasks,
      environment: {'TUTOR_TODO_TOKEN_FILE': '${key.path}.todo'},
      warn: printOnFailure,
      post: _post,
    ),
    command: 'tutor',
    now: () => _now,
  );
  late final _trial = Trial(
    _analyst,
    _files,
    program: const ['tutor'],
    environment: const {'HOME': '/h'},
    run: (command) async {
      ran.add([
        for (final one in command)
          if (!one.startsWith('--working') &&
              !one.startsWith('-E') &&
              one != 'tutor')
            one,
      ]);
      return command.contains('is-active') ? 3 : 0;
    },
  );
  late final _approved = ApprovedPart(_reports, _applier, now: () => _now);

  Future<Json> _model(String rules, String ask, Json form) async {
    final answer = (replies[calls.length]! as List<Object?>)[3];
    calls.add([rules, ask, form, answer]);
    if (answer is Json) return answer;
    throw const RequestError(.modelError, 'the model said no');
  }

  Future<TodoReply> _post(
    String url,
    Map<String, String> headers,
    Json message,
  ) async {
    posted.add([
      url,
      {...headers},
      message,
    ]);
    if (!isTodoUp) throw const TodoError('down');
    final text = jsonEncode({
      'result': {
        'content': [
          {'text': 'filed żółw'},
        ],
      },
    });
    return (session: 's1', text: 'event: x\ndata: $text\n');
  }

  static List<Object?> _said(({int code, String text}) answer) => [
    answer.code,
    [answer.text],
  ];

  FinishedUnit get _wanted => _analyst.evidence.finished().last;

  Future<List<Object?>> step(String name, File wishes) async {
    switch (name) {
      case 'ask':
        return _said(await _trial.ask(_unit));
      case 'work':
        return _said(await _trial.work(_unit));
      case 'wish':
        wishes.copySync(_files.wishes.path);
        return [null, <String>[]];
      case 'todo':
        isTodoUp = true;
        return [null, <String>[]];
      case 'measure':
        final found = await _analyst.measure(_wanted);
        return [
          0,
          [measuredText(_unit, found.solves)],
        ];
      case 'prompt':
        return [
          0,
          [(await _analyst.measure(_wanted)).question],
        ];
      case 'retry':
        final said =
            'queued: ${_watch.retry(_unit)} failed marker(s) cleared; '
            'the worker runs $_unit next';
        return [
          0,
          [said],
        ];
      case 'tick':
        return [(await _watch.tick()).name, <String>[]];
      default:
        try {
          return _said(await _approved.apply(_unit, isForced: name == 'force'));
        } on RequestError catch (error) {
          return [error.message, <String>[]];
        }
    }
  }
}

/// The commands differ: each side names its own program.
Object? _sameCommands(Object? value) => jsonDecode(
  jsonEncode(value)
      .replaceAll(
        'cd ~/.local/lib/tutor-live/current && '
            '~/src/tutor/.venv/bin/python -m tutor',
        'tutor',
      )
      .replaceAll('python -m tutor', 'tutor'),
);

final _random = RegExp('"(eid|hmac)": ?"[^"]*"');

Map<String, Object?> _texts(Directory home) => {
  for (final MapEntry(:key, :value) in filesOf(home).entries)
    if (key.contains('/data/') || key.startsWith('data/'))
      if (!key.endsWith('.lock') && !key.contains('/.'))
        key: _sameCommands(value.replaceAll(_random, '"id":""')),
};

void main() {
  // A day more, and the code of a problem is not waited for any longer.
  for (final (name, age, isOpen) in [
    ('waits for code', 0, false),
    ('goes on', 90000, false),
    ('renews a later module', 90000, true),
  ]) {
    test('a unit that $name', () async {
      final base = Directory.systemTemp.createTempSync('postmortem_twin');
      addTearDown(() => base.deleteSync(recursive: true));
      final python = Directory('${base.path}/python/home')
        ..createSync(recursive: true);
      final dart = Directory('${base.path}/dart/home');
      dart.parent.createSync();
      final key = File('${base.path}/key');
      final twin =
          (await askPython('postmortem_twin.py', {
                'home': python.path,
                'copy': dart.path,
                'key': key.path,
                'now': _now,
                'age': age,
                'open': isOpen,
                'steps': _steps,
              }))!
              as Json;
      final side = _Side(dart, key, twin['calls']! as List<Object?>);
      final wishes = File('${python.path}/guard/postmortem_dry_run.json');
      final expected = _sameCommands(twin['out'])! as List<Object?>;
      for (final (at, step) in _steps.indexed) {
        expect(
          await side.step(step, wishes),
          expected[at],
          reason: 'step $at: $step',
        );
      }
      expect(side.calls, twin['calls']);
      expect(side.shown, twin['shown']);
      expect(side.posted, _sameCommands(twin['posted']));
      expect(side.ran, twin['ran']);
      expect(_texts(dart), _texts(python));
    });
  }
}
