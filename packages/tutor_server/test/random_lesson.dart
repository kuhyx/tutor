/// Lessons of random steps, which a Python twin can do again.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:claude_agent/claude_agent.dart';
import 'package:gatelock/gatelock.dart';
import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/app_change.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/delivery.dart';
import 'package:tutor_server/src/engine.dart';
import 'package:tutor_server/src/learn_module.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/live_lesson.dart';
import 'package:tutor_server/src/media.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/model_fault.dart';
import 'package:tutor_server/src/model_host.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/stats.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

import 'fake_curriculum.dart';
import 'lesson_fakes.dart';
import 'lesson_replies.dart';
import 'subjects.dart';

const lessonPages = {
  'https://oil.example/a': 'It is known that oil cools the parts of an engine.',
};
const gatedSubject = 'leetcode-easy-algorithms-in-typescript';

/// Keeps the order of what it mixes, and counts the ids.
class _Counter implements Random {
  int _made = 0;

  @override
  int nextInt(int max) => max == 0x10000 ? ++_made : max - 1;

  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;
}

class _ScriptedSession extends TutorSession {
  new(this.lesson, String system, ModelHost host)
    : super(
        ClaudeOptions(program: '', folder: '', systemPrompt: system),
        host,
      ) {
    lesson.asked.add(['system', system]);
  }

  final RandomLesson lesson;

  @override
  Future<Reply> askRaw(Object prompt, {TraceObserver? onTrace}) async {
    final reply = inventReply(isFree: lesson.isFree);
    lesson.replies.add(reply);
    lesson.asked.add(['ask', jsonDecode(jsonEncode(prompt))]);
    lesson.now += reply['takes']! as num;
    if (reply.containsKey('restarts')) restarts++;
    if (reply['error'] case final String why) throw SessionError(why);
    backend = Backend.values.byName(reply['backend']! as String);
    return Reply(
      structured: jsonDecode(jsonEncode(reply['turn'])),
      text: reply['text']! as String,
      cost: 0.25,
      steps: [
        for (final step in reply['trace']! as List<Object?>)
          (step! as Map).cast<String, String>(),
      ],
    );
  }

  @override
  Future<void> close() async => lesson.asked.add(['close']);
}

/// One data folder and its engine.
class RandomLesson {
  new(
    this.root,
    this.key,
    this.phase, {
    required this.isFree,
    this.favourite,
    this.serve,
  }) {
    restart();
  }

  final Directory root;
  final File key;
  final File phase;
  final bool isFree;

  /// The subject of every other step.
  final String? favourite;

  /// Does a step in another way, or returns null to leave it to the engine.
  final Future<Object?>? Function(Json step)? serve;
  final replies = <Json>[];
  final steps = <Json>[];
  List<Object?> asked = [];
  double now = 1791000000;
  late Engine engine;
  late final ledger = CreditLedger(
    LedgerPaths(folder: root, keyFile: key),
    warn: printOnFailure,
  );
  final _random = _Counter();

  void restart() {
    final clock = LessonClock(() => now);
    final host = ModelHost(
      faults: ModelFaults(
        warn: printOnFailure,
        toast: () async {},
        isStopping: () => false,
        reporter: ErrorReporter(
          app: 'tutor',
          repo: 'kuhyx/tutor',
          spool: '${root.parent.path}/spool',
          warn: printOnFailure,
        ),
      ),
      outages: Outages(
        OutageLog(root, warn: printOnFailure),
        now: () => now,
        warn: printOnFailure,
      ),
      warn: printOnFailure,
      random: _random,
    );
    engine = Engine(
      Store(root),
      fakeCurriculum(
        root,
        key: key,
        phase: phase,
        pages: lessonPages,
        clock: () => clock.ms,
        model: _judge,
      ),
      Directory('../..'),
      clock: clock,
      credit: UnitCredit(ledger),
      media: Media(
        images: Pictures(),
        diagrams: Drawings(),
        warn: printOnFailure,
      ),
      apps: AppChanges(root, board: null, warn: printOnFailure),
      rework: ReworkHistory(
        guard: Directory('${root.path}/none'),
        sessions: Directory('${root.path}/none'),
        warn: printOnFailure,
      ),
      openSession: (system) => _ScriptedSession(this, system, host),
      isSimulated: true,
      random: _random,
    );
  }

  /// Answers in the place of the fixed answers, if there is one.
  AskModel? model;

  Future<Json> _judge(String rules, String ask, Json form) async {
    if (model case final model?) return await model(rules, ask, form);
    if (!(form['properties']! as Json).containsKey('verdicts')) {
      return {
        'front': 'What does oil do?', 'back': 'It cools.', 'quote': 'oil', //
      };
    }
    final listed = jsonDecode(ask.split('Cards:\n').last) as List<Object?>;
    return {
      'verdicts': [
        for (final card in listed.cast<Json>())
          {
            'id': card['id'],
            'why': 'w',
            'broken': [
              if ('${card['front']}'.contains('awful')) 'one_term', //
            ],
          },
      ],
    };
  }

  Json _invent() {
    final folder = Directory('${root.path}/sessions');
    final names = [
      if (folder.existsSync())
        for (final file in folder.listSync())
          file.uri.pathSegments.last.replaceFirst('.jsonl', ''),
    ]..sort();
    final live = engine.live;
    final device = one(['desktop', 'desktop', 'phone']);
    final isFirst = steps.isEmpty && rarely(3);
    final op = isFirst
        ? 'module'
        : live == null && rarely(2)
        ? 'start'
        : one([
            for (var many = 14; many > 0; many--) 'reply',
            'start', 'next', 'next', 'stop', 'done', 'done', 'continue', //
            'module', 'restart', 'backfill', 'cards', 'stats',
            if (names.isNotEmpty) ...['resume', 'follow', 'follow', 'phone'],
          ]);
    // The others are used up too soon for a module to start.
    final subject = isFirst || op == 'module' && rarely(2)
        ? 'fresh'
        : favourite != null && rarely(2)
        ? favourite
        : one([...pickSubjects, 'fresh', 'fresh', null, 'nothing']);
    final card = live != null && rarely(2) ? live.card.id : one(cardIds);
    return {
      'op': op,
      'at': now += one([2, 30, 65, 130, 400, 700, if (rarely(9)) 50000]),
      'device': device,
      'subject': subject,
      ...switch (op) {
        'start' => {
          'card': rarely(3) ? card : null,
          'struggling': rarely(5), //
        },
        'done' => {'card': card, 'done': !rarely(3)},
        'stats' => {'outage': rarely(3)},
        'module' => {
          'module': one(['m0', 'm0', 'm1', 'm9']),
        },
        'reply' => {
          'text': one([
            'It is a coil that pulls the contact when a current flows',
            'idk',
            'A: b (picked option)',
            'remove this card',
            'żółw',
          ]),
          'id': rarely(6) ? 'same' : 'm$now',
          'ahead': one<double>([0, 0, 90, -5]),
          'sent': rarely(4) ? now - 12 : null,
          'received': rarely(5) ? now - 2 : null,
        },
        'resume' || 'follow' || 'phone' => {'session': one(names)},
        _ => const <String, Object?>{},
      },
    };
  }

  Future<Object?> _run(Json step) async {
    final subject = step['subject'] as String?;
    final device = Device.of(step['device']);
    final file = File('${root.path}/sessions/${step['session']}.jsonl');
    switch (step['op']) {
      case 'start':
        return await engine.start(
          card: step['card'] as String?,
          subject: subject,
          device: device,
          isStruggling: step['struggling']! as bool,
        );
      case 'reply':
        return await engine.reply(
          step['text']! as String,
          ahead: step['ahead']! as double,
          messageId: step['id']! as String,
          via: Delivery(
            sentAt: step['sent'] as double?,
            receivedAt: step['received'] as double?,
            device: device,
          ),
        );
      case 'next':
        return await engine.nextCard(device: device);
      case 'stop':
        return await engine.stop();
      case 'done':
        return await engine.setCardDone(
          step['card']! as String,
          isDone: step['done']! as bool,
          subject: subject,
        );
      case 'resume':
        return await engine.resume(file);
      case 'follow':
        return await engine.openFollowUp(file);
      case 'continue':
        return [await engine.continueSubject(subject), engine.state()];
      case 'module':
        return [
          await startModule(
            engine,
            step['module']! as String,
            subject: subject,
            card: null,
            device: device,
          ),
          engine.state(),
        ];
      case 'restart':
        restart();
        return [await engine.resumeLatest(), engine.state()];
      case 'backfill':
        await engine.pay.payToday();
        return engine.state();
      case 'phone':
        return [
          await engine.pay.payPhone(step['session']! as String),
          engine.state(),
        ];
      case 'stats':
        if (step['outage']! as bool) {
          OutageLog(root, warn: printOnFailure).record('network', now);
        }
        return statsOf(engine.all, ledger);
      default:
        engine.recordModules();
        return engine.cards();
    }
  }

  /// Does one step and gives what Python has to say of it too.
  Future<Object?> step() async {
    final step = _invent();
    steps.add(step);
    asked = [];
    Object? result;
    try {
      result = await (serve?.call(step) ?? _run(step));
    } on RequestError catch (error) {
      result = ['refused', error.code.word, error.message];
    } on SessionError catch (error) {
      result = ['failed', error.message];
    } on ClaudeUnavailable catch (error) {
      result = ['outage', error.reason];
    } on TimeoutException catch (error) {
      result = ['failed', error.message];
    }
    return jsonDecode(jsonEncode([result, asked]));
  }
}

/// Writes to [file] that the guard lets the module `m0` of [gatedSubject] be
/// taught, signed with `secret`.
File writePhase(File file) {
  final row = <String, Object?>{
    'kind': 'theory_phase',
    'at': '2026-10-03T10:00:00+00:00',
    'detail': {
      'phase': 'theory',
      'unit': 'm0',
      'teachable': [
        [gatedSubject, 'm0'],
      ],
    },
  };
  row['hmac'] = rowSignature(row, utf8.encode('secret'));
  return file..writeAsStringSync(jsonEncode(row));
}
