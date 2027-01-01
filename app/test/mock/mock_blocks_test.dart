import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/mock/mock_models.dart';
import 'package:tutor/mock/mock_queue.dart';
import 'package:tutor/mock/mock_requests.dart';
import 'package:tutor/mock/mock_session.dart';

import '../support/no_words.dart';
import '../support/ui.dart';
import 'mock_fixtures.dart';
import 'mock_support.dart';

const int _start = 1000000;
const int _quarter = 15 * 60000;

/// [paperData] in two sections; `second` is when the second one started.
Map<String, dynamic> _paper({int? second}) => {
  ...paperData,
  'minutes': 30,
  'deadline_ms': (second ?? _start) + _quarter,
  'blocks': [
    {
      'tasks': ['q1', 'q2'],
      'minutes': 15,
      'started_ms': _start,
      'deadline_ms': _start + _quarter,
    },
    {
      'tasks': ['p1', 's1'],
      'minutes': 15,
      if (second != null) ...{
        'started_ms': second,
        'deadline_ms': second + _quarter,
      },
    },
  ],
};

void main() {
  late Rig rig;
  setUp(() => rig = Rig());

  Finder key(String k) => find.byKey(ValueKey(k));

  test('one constant: 15, and no section runs longer', () {
    expect(mockBlockMinutes, 15);
    final paper = parsePaper({
      ..._paper(),
      'blocks': [
        {
          'tasks': ['q1'],
          'minutes': 40,
          'started_ms': _start,
          'deadline_ms': _start + 40 * 60000,
        },
      ],
    });
    expect(paper.blocks.single.minutes, 15);
    expect(paper.blocks.single.deadlineMs, _start + _quarter);
  });

  test('start asks for sections', () {
    expect(mockStart(60).body, containsPair('blocks', true));
  });

  testWidgets("shows the section's clock, number and tasks only", (t) async {
    await rig.pumpTest(t, session: rig.session(paper: _paper()));
    expect(find.text('14:00'), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);
    expect(key('nav-0'), findsOneWidget);
    expect(key('nav-1'), findsOneWidget);
    expect(key('nav-2'), findsNothing);
    await expectNoWords(t, 'mock section');
  });

  testWidgets('time up rests with no clock; next starts section 2', (t) async {
    final m = await rig.pumpTest(t, session: rig.session(paper: _paper()));
    rig.clock = _start + _quarter + 1000;
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(m.resting, isTrue);
    expect(key('clock'), findsNothing);
    expect(key('block-0-done'), findsOneWidget);
    expect(key('block-1-next'), findsOneWidget);
    expect(find.text('15:00'), findsOneWidget);
    await expectNoWords(t, 'mock rest');
    // Resting for days changes nothing and grades nothing.
    rig.clock += 86400000;
    await t.pump(const Duration(seconds: 30));
    expect(mockBodies(rig.db), isEmpty);

    await t.tap(key('next-block'));
    await t.pump(const Duration(milliseconds: 50));
    final sent = mockBodies(rig.db).single;
    expect((sent['op'], sent['block']), ('next', 1));
    await answer(t, rig.db, rig.stream, data: _paper(second: rig.clock));
    expect(m.resting, isFalse);
    expect(find.text('15:00'), findsOneWidget);
    expect(find.text('2/2'), findsOneWidget);
    expect(key('nav-2'), findsOneWidget);
    expect(key('nav-0'), findsNothing);
    expect(key('end-block'), findsNothing);
  });

  testWidgets('a section can be ended early, after asking', (t) async {
    final m = await rig.pumpTest(t, session: rig.session(paper: _paper()));
    await t.tap(key('end-block'));
    await t.pumpAndSettle();
    await t.tap(key('cancel'));
    await t.pumpAndSettle();
    expect(m.resting, isFalse);
    await t.tap(key('end-block'));
    await t.pumpAndSettle();
    await t.tap(key('confirm'));
    await t.pumpAndSettle();
    expect(m.resting, isTrue);
    expect(key('next-block'), findsOneWidget);
    // Still there after the app was closed.
    final back = await loadMockSession(
      rig.kv,
      MockAnswerQueue(rig.kv),
      relayAnswerSender(rig.s.relay),
      now: () => rig.clock,
    );
    expect((back!.resting, back.block), (true, 0));
  });

  testWidgets("the last section's end grades the test", (t) async {
    rig.clock = _start + 2 * _quarter;
    final m = rig.session(paper: _paper(second: _start + _quarter));
    await rig.pumpTest(t, session: m, settle: false);
    await t.pump(const Duration(milliseconds: 50));
    expect(m.resting, isFalse);
    expect(mockBodies(rig.db).single['op'], 'finish');
  });

  testWidgets('a bad next reply keeps resting; a graded one opens the result', (
    t,
  ) async {
    final m = rig.session(paper: _paper())..endBlock();
    await rig.pumpTest(t, session: m);
    await t.tap(key('next-block'));
    await t.pump(const Duration(milliseconds: 50));
    await answer(t, rig.db, rig.stream);
    expect((m.resting, m.result), (true, null));
    await t.tap(key('next-block'));
    await t.pump(const Duration(milliseconds: 50));
    await answer(
      t,
      rig.db,
      rig.stream,
      data: {..._paper(), 'result': resultData},
    );
    expect(m.result, isNotNull);
    expect(key('next-block'), findsNothing);
  });

  testWidgets('a third section is marked as still to come', (t) async {
    final paper = _paper();
    final blocks = paper['blocks']! as List<Map<String, Object?>>;
    final m = rig.session(
      paper: {
        ...paper,
        'blocks': [
          blocks.first,
          {
            'tasks': ['p1'],
            'minutes': 15,
          },
          {
            'tasks': ['s1'],
            'minutes': 10,
          },
        ],
      },
    )..endBlock();
    await rig.pumpTest(t, session: m);
    expect(key('block-2-to-come'), findsOneWidget);
    await expectNoWords(t, 'mock rest, three sections');
  });
}
