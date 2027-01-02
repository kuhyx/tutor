import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_paths.dart';
import 'package:tutor_server/src/flag_scan.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/relay/card_work.dart';
import 'package:tutor_server/src/relay/request.dart';
import 'package:tutor_server/src/relay/request_server.dart';
import 'package:tutor_server/src/store.dart';

import 'relay_rig.dart';
import 'subjects.dart';
import 'sync_rig.dart';

const _session = '20261003-100000-ab12';

String _line(Json event) => '${jsonEncode(event)}\n';

/// Writes down what is asked of it, and has two old modules.
class _Paths implements CardPaths {
  final List<String> written = [];
  final List<(String, String)> old = [('a', 'm0'), ('a', 'm1')];

  @override
  List<(String, String)> pending() => [...old];

  @override
  Future<int> write(String subject, String module) async {
    written.add('$subject/$module');
    if (module == 'm0') throw StateError('no model');
    old.remove((subject, module));
    return 1;
  }

  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

void main() {
  late RelayRig rig;
  late RequestServer server;
  late CardWork work;
  late _Paths paths;
  late Future<void> Function(Flagged flagged) fix;
  final fixed = <String>[];
  var synced = 0;
  final ids = UlidGenerator(random: chance);

  File file(String name) => File('${rig.lesson.root.path}/$name');
  Json read(String name) =>
      jsonDecode(file('subjects/fresh/$name.json').readAsStringSync()) as Json;
  void save(String name, Json data) =>
      writeText(file('subjects/fresh/$name.json'), jsonEncode(data));
  List<Json> modules(Json plan) =>
      (plan['modules']! as List<Object?>).cast<Json>();

  /// Flags the cards [names] of the subject `fresh`, and nothing else.
  void flag(List<String> names) {
    final cards = read('cards');
    writeText(
      file('log.jsonl'),
      [
        for (final name in names)
          _line({
            'eid': ids.next(at: rig.ms),
            'dev': rigPhone,
            'at': rig.ms,
            'k': 'flag',
            's': 'fresh',
            'c': name,
            'rev': (cards[name]! as Json)['rev'],
            'reason': 'wrong',
          }),
      ].join(),
    );
  }

  setUp(() async {
    rig = await RelayRig.open();
    server = rig.serverWith({});
    paths = _Paths();
    fixed.clear();
    synced = 0;
    final scan = FlagScan(rig.engine.all);
    fix = (flagged) async {
      fixed.add(flagged.card);
      scan.mark(flagged.ids);
    };
    work = CardWork(
      rig.parts,
      server,
      paths: paths,
      outages: OutageLog(rig.lesson.root, warn: rig.logged.add),
      fix: (flagged) => fix(flagged),
      sync: () async => synced++,
      look: const Duration(milliseconds: 5),
    );
    final cards = {
      for (final MapEntry(:key, :value) in read('cards').entries)
        key: {...value! as Json, 'suspended': false},
    };
    for (final name in ['c0-1', 'c0-2', 'c1-1']) {
      cards[name] = {...cards['c0-1']!, 'module': 'm${name[1]}'};
    }
    save('cards', cards);
  });

  Future<void> allFixed() => rig.until(() async => work.fixing.isEmpty);

  test(
    'the flags of a module are fixed one by one, modules together',
    () async {
      flag(['c0-1', 'c0-2', 'c1-1']);
      final first = fix;
      final gate = Completer<void>();
      fix = (flagged) async {
        await gate.future;
        await first(flagged);
      };
      work.fixFlags();
      expect(work.fixing.keys, {'fresh/m0', 'fresh/m1'});
      work.fixFlags(); // starts none twice
      gate.complete();
      await allFixed();
      expect(fixed, unorderedEquals(['c0-1', 'c0-2', 'c1-1']));
      expect(fixed.indexOf('c0-1'), lessThan(fixed.indexOf('c0-2')));
      expect(synced, 3);
      work.fixFlags();
      expect(work.fixing, isEmpty);
    },
  );

  test('a card whose fix failed rests, the others go on', () async {
    flag(['c0-1', 'c0-2']);
    final first = fix;
    fix = (flagged) async {
      if (flagged.card == 'c0-1') throw StateError('no model');
      await first(flagged);
    };
    work.fixFlags();
    await allFixed();
    expect(fixed, ['c0-2']);
    expect(synced, 1);
    expect(rig.logged, contains(contains('fix of fresh/m0/c0-1 failed')));
    work.fixFlags();
    expect(work.fixing, isEmpty);
  });

  test('a module that a run of redraft will write is left alone', () async {
    flag(['c0-1', 'c1-1']);
    writeText(
      file('redraft/run.json'),
      jsonEncode({
        'started': 1,
        'units': [
          {'subject': 'fresh', 'module': 'm0', 'state': 'pending'},
          {'subject': 'fresh', 'module': 'm1', 'state': 'done'},
        ],
      }),
    );
    work.fixFlags();
    await allFixed();
    expect(fixed, ['c1-1']);
    await work.writePaths();
    expect(paths.written, isEmpty);
  });

  test('a plan that fails is not tried again', () async {
    for (var round = 0; round < 3; round++) {
      await work.writePaths();
    }
    expect(paths.written, ['a/m0', 'a/m1']);
    expect(rig.logged, contains(contains('the plans of a/m0 failed')));
  });

  group('the stock', () {
    setUp(() {
      final plan = read('plan');
      for (final module in modules(plan)) {
        module['status'] = module['id'] == 'm2' ? 'locked' : 'ready';
        module.remove('pregenerated');
      }
      save('plan', plan);
      save('cards', {
        for (final MapEntry(:key, :value) in read('cards').entries)
          if ((value! as Json)['module'] != 'm2') key: value,
      });
      writeText(
        file('log.jsonl'),
        _line({
          'eid': ids.next(at: rig.ms),
          'dev': rigPhone,
          'at': rig.ms,
          'k': 'taught',
          's': 'fresh',
          'c': 'c0-1',
        }),
      );
    });

    Object? status() =>
        modules(read('plan')).firstWhere((one) => one['id'] == 'm2')['status'];

    test('is one module that the queue gets', () async {
      await work.fillStock();
      expect(status(), 'generating');
      expect(synced, 1);
      await work.fillStock();
      expect(synced, 1);
    });

    test('waits while Claude is away', () async {
      OutageLog(
        rig.lesson.root,
        warn: fail,
      ).record('rate_limit', rig.lesson.now);
      await work.fillStock();
      expect(status(), 'locked');
    });

    test('waits for a reply', () async {
      server.current[Lane.chat] = requestId(1);
      await work.fillStock();
      expect(status(), 'locked');
      var isOver = false;
      final over = work.wait().whenComplete(() => isOver = true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(isOver, isFalse);
      server.current.clear();
      await over;
    });
  });

  test('a message without a reply counts for 15 minutes', () {
    final transcript = file('sessions/$_session.jsonl');
    bool isWaiting() => work.isBusy;
    expect(isWaiting(), isFalse);
    writeText(transcript, '{"type": "start"}\n{"type": "learner"}\n');
    expect(isWaiting(), isTrue);
    transcript.setLastModifiedSync(
      DateTime.now().subtract(const Duration(minutes: 16)),
    );
    expect(isWaiting(), isFalse);
    writeText(transcript, '{"type": "learner"}\n{"type": "tutor"}\n');
    expect(isWaiting(), isFalse);
    writeText(transcript, '{"type": "learner"}\n{"type": "lea');
    expect(isWaiting(), isFalse);
    writeText(transcript, '');
    expect(isWaiting(), isFalse);
  });

  test('a sandbox does no work on cards', () {
    expect(work.jobs({'TUTOR_CARD_WORK': 'off'}), isEmpty);
    expect(work.jobs({}), hasLength(3));
  });
}
