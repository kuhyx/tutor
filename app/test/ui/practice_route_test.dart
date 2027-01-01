// `/practice/<subject>/<module>`, a module's practice: the route opens a
// scenario, kind chips switch, own code picks a repo and attaches, a lab runs.
import 'dart:async';

import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/plan.dart';
import 'package:tutor/practice/practice_requests.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/ui/module_tile.dart';
import 'package:tutor/ui/nav.dart';
import 'package:tutor/ui/practice/practice_parts.dart';
import 'package:tutor/ui/practice/practice_screen.dart';
import 'package:tutor/widgets/cue_chip.dart';

import '../support/fake_rtdb.dart';
import '../support/fake_stream.dart';
import '../support/ui.dart';

const Map<String, Object?> _task = {
  'title': 'Review the queue',
  'brief_md': 'A teammate adds Kafka for 10 jobs a day.',
  'criteria': ['Names the simplest thing'],
  'starter': '',
};

Map<String, Object?> _opened({
  String kind = 'scenario',
  String status = 'open',
  Map<String, Object?>? run,
  List<Object?> thread = const [],
}) => {
  'practice_id': '0a1b2c3d4e5f',
  'subject': 'design',
  'module': 'boring',
  'module_title': 'Boring design',
  'kind': kind,
  'repo': kind == 'own_code' ? 'app' : null,
  'status': status,
  'task': _task,
  'thread': thread,
  'code': kind == 'lab' ? 'print(1)' : '',
  'last_run': run,
  'files': kind == 'own_code' ? ['app.py'] : <Object?>[],
  'passed': 2,
  'repos': const <Object?>[],
};

const Map<String, Object?> _run = {
  'ok': false,
  'returncode': 1,
  'timed_out': false,
  'ms': 40,
  'stdout': 'loss 0.1',
  'stderr': 'Traceback',
};

void main() {
  test('bodies: an attach is a path or a commit; parse errors throw', () {
    final open = practiceOpen(
      'd',
      'm',
      PracticeKind.ownCode,
      repo: 'app',
      fresh: true,
    );
    expect(open.body, {
      'subject': 'd',
      'module': 'm',
      'kind': 'own_code',
      'repo': 'app',
      'new': true,
    });
    Object? attach(String a) =>
        (practiceTurn('p', 't', repo: 'app', attach: a).body as Map)['attach'];
    expect(attach('abc1234'), {'repo': 'app', 'commit': 'abc1234'});
    expect(attach('lib/a.dart'), {'repo': 'app', 'path': 'lib/a.dart'});
    expect(practiceTurn('p', 't').body, {'practice_id': 'p', 'text': 't'});
    expect(() => parsePracticeOpened({}), throwsA(isA<FormatException>()));
    expect(
      parsePracticeOpened({..._opened(), 'module_title': null})
          .state!
          .moduleTitle,
      'boring',
    );
    expect(parsePracticeTurn({'status': 'open'}).verdict, 'none');
  });

  Future<(FakeRtdb, FakeStream)> route(WidgetTester t, String path) async {
    final db = fixtureDb();
    final stream = FakeStream();
    final s = await fixtureServices(db, stream);
    late BuildContext ctx;
    await pumpScreen(
      t,
      Builder(
        builder: (context) {
          ctx = context;
          return const SizedBox();
        },
      ),
    );
    final opening = openRoute(ctx, s, path);
    await sent(t);
    expect(opening, isNotNull);
    return (db, stream);
  }

  Future<Map<String, dynamic>> say(
    WidgetTester t,
    FakeRtdb db,
    String s,
  ) async {
    await t.enterText(find.byKey(const ValueKey('answer')), s);
    await t.pump();
    await t.tap(find.byKey(const ValueKey('send')));
    await sent(t);
    return lastRequest(db).$2;
  }

  testWidgets('a scenario: open, answer, pass, then a new task', (t) async {
    final (db, stream) = await route(t, '/practice/design/boring');
    expect(find.byType(PracticeScreen), findsOneWidget);
    final (_, open) = lastRequest(db);
    expect(open['kind'], 'practice_open');
    expect(open['body'], {
      'subject': 'design',
      'module': 'boring',
      'kind': 'scenario',
    });
    final old = {'mine': true, 'md': 'Earlier.'};
    await answer(t, db, stream, data: _opened(thread: [old]));
    expect(find.text('Boring design'), findsOneWidget);
    expect(find.text('Review the queue'), findsOneWidget);
    expect(find.text('Earlier.'), findsOneWidget);
    expect(find.byKey(const ValueKey('attach')), findsNothing);
    final turn = await say(t, db, 'Use a cron job');
    expect(turn['body'], {
      'practice_id': '0a1b2c3d4e5f',
      'text': 'Use a cron job',
    });
    await answer(
      t,
      db,
      stream,
      data: {
        'reply_md': 'Yes.',
        'verdict': 'pass',
        'status': 'passed',
        'passed': 3,
      },
    );
    expect(find.text('Yes.'), findsOneWidget);
    expect(find.byIcon(Icons.verified), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('practice-new')));
    await sent(t);
    expect(lastRequest(db).$2['body'], containsPair('new', true));
    await answer(t, db, stream, data: {'reply_md': ''});
    expect(find.byType(CueChip), findsOneWidget);
    await expectWcagAaa(t);
  });

  testWidgets('a half-written answer and lab code outlive the page', (t) async {
    final (db, stream) = await route(t, '/practice/design/boring');
    final s = t.widget<PracticeScreen>(find.byType(PracticeScreen)).services;
    Future<void> reopen(Map<String, Object?> data) async {
      final nav = t.state<NavigatorState>(find.byType(Navigator).first)..pop();
      await t.pumpAndSettle();
      expect(find.byType(PracticeScreen), findsNothing);
      unawaited(openPractice(nav.context, s, 'design', 'boring'));
      await sent(t);
      await answer(t, db, stream, data: data);
      await t.pump();
    }

    String box(Finder f) => t.widget<TextField>(f).controller!.text;
    final answerBox = find.byKey(const ValueKey('answer'));
    await answer(t, db, stream, data: _opened());
    await t.enterText(answerBox, 'Step 1: ten jobs fit in cron.');
    await reopen(_opened());
    expect(box(answerBox), 'Step 1: ten jobs fit in cron.');
    // Sent, but he leaves before the reply: kept until the thread has it.
    await t.tap(find.byKey(const ValueKey('send')));
    await sent(t);
    expect(box(answerBox), '');
    await reopen(_opened());
    expect(box(answerBox), 'Step 1: ten jobs fit in cron.');
    final mine = {'mine': true, 'md': 'Step 1: ten jobs fit in cron.'};
    await reopen(_opened(thread: [mine]));
    expect(box(answerBox), '');
    // The lab's code, before it ever ran.
    await t.tap(find.byKey(const ValueKey('kind-lab')));
    await sent(t);
    await answer(t, db, stream, data: _opened(kind: 'lab'));
    final code = find.byType(TextField).first;
    expect(box(code), 'print(1)');
    await t.enterText(code, 'print(2)');
    await t.tap(find.byKey(const ValueKey('kind-scenario')));
    await sent(t);
    await answer(t, db, stream, data: _opened());
    await t.tap(find.byKey(const ValueKey('kind-lab')));
    await sent(t);
    await answer(t, db, stream, data: _opened(kind: 'lab'));
    expect(box(code), 'print(2)');
  });

  testWidgets('own code: pick a repo, then attach a file', (t) async {
    final (db, stream) = await route(t, '/practice/design/boring');
    await answer(t, db, stream, data: _opened());
    await t.tap(find.byKey(const ValueKey('kind-own_code')));
    await sent(t);
    expect(lastRequest(db).$2['body'], containsPair('kind', 'own_code'));
    await answer(
      t,
      db,
      stream,
      data: {
        'needs_repo': true,
        'repos': [
          {'name': 'app', 'last': '2026-11-30'},
        ],
      },
    );
    await t.tap(find.byKey(const ValueKey('repo-app')));
    await sent(t);
    expect(lastRequest(db).$2['body'], containsPair('repo', 'app'));
    await answer(t, db, stream, data: _opened(kind: 'own_code'));
    expect(find.text('app.py'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('attach')), 'app.py');
    final turn = await say(t, db, 'See this');
    expect(
      turn['body'],
      containsPair('attach', {'repo': 'app', 'path': 'app.py'}),
    );
    await answer(
      t,
      db,
      stream,
      data: {'reply_md': '', 'verdict': 'none', 'status': 'open'},
    );
    expect(find.text('See this'), findsOneWidget);
    expect(find.byType(CueChip), findsNothing);
    await expectWcagAaa(t);
  });

  testWidgets('a lab runs its code; an unfit kind is a tutor bubble', (
    t,
  ) async {
    final (db, stream) = await route(t, '/practice/design/boring');
    await answer(t, db, stream, data: _opened());
    await t.tap(find.byKey(const ValueKey('kind-lab')));
    await sent(t);
    await answer(
      t,
      db,
      stream,
      data: _opened(kind: 'lab', run: _run),
    );
    expect(find.text('Traceback'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'print(2)');
    await t.tap(find.byKey(const ValueKey('run')));
    await sent(t);
    final (_, run) = lastRequest(db);
    expect(run['kind'], 'practice_run');
    expect(run['body'], {'practice_id': '0a1b2c3d4e5f', 'code': 'print(2)'});
    await answer(
      t,
      db,
      stream,
      data: {..._run, 'ok': true, 'returncode': 0, 'stderr': ''},
    );
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('kind-scenario')));
    await sent(t);
    await answer(t, db, stream, data: {'unfit': 'No numbers here.'});
    expect(find.text('No numbers here.'), findsOneWidget);
    await expectWcagAaa(t);
  });

  testWidgets('a short /practice route opens nothing', (t) async {
    final (db, _) = await route(t, '/practice/design');
    expect(find.byType(PracticeScreen), findsNothing);
    expect(getAt(db.root, 'tutor/v1-e2e/requests'), isNull);
  });

  testWidgets('a timed-out run shows its glyph', (t) async {
    await pumpScreen(
      t,
      const Scaffold(
        body: PracticeRunView((
          ok: false,
          returncode: -9,
          timedOut: true,
          ms: 30000,
          stdout: '',
          stderr: '',
        )),
      ),
    );
    expect(find.byIcon(Icons.timer_off_outlined), findsOneWidget);
    await expectWcagAaa(t);
  });

  testWidgets('the module tile offers practice once it has cards', (t) async {
    var opened = 0;
    Module module(int cards) => Module.fromJson({
      'id': 'boring',
      'title': 'Boring design',
      'status': 'ready',
      'cards': cards,
    });
    await pumpScreen(
      t,
      Scaffold(
        body: ModuleProgressTile(
          module: module(3),
          onRetry: () {},
          onPractice: () => opened++,
        ),
      ),
    );
    await t.tap(find.byKey(const ValueKey('practice-boring')));
    expect(opened, 1);
    await pumpScreen(
      t,
      Scaffold(
        body: ModuleProgressTile(
          module: module(0),
          onRetry: () {},
          onPractice: () => opened++,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('practice-boring')), findsNothing);
  });
}
