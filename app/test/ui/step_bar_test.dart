/// The step bar: which step runs, how many remain, the time waited; all of
/// it without a painted word (kuhy, 2026-12-24).
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/request.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/step_bar.dart';
import 'package:tutor/util/load_steps.dart';

import '../support/fake_stream.dart';
import '../support/label_finders.dart';
import '../support/no_words.dart';
import '../support/ui.dart';

void main() {
  test('the clock reads as a clock', () {
    expect(waitClock(Duration.zero), '0:00');
    expect(waitClock(const Duration(seconds: 7)), '0:07');
    expect(waitClock(const Duration(minutes: 12, seconds: 5)), '12:05');
    expect(
      waitClock(const Duration(hours: 1, minutes: 2, seconds: 3)),
      '1:02:03',
    );
  });

  test('a step has a glyph and a one-word name; no list shows one twice', () {
    for (final step in LoadStep.values) {
      expect(stepGlyph(step).tooltip, matches(RegExp(r'^[A-Z][a-z]+$')));
    }
    const lists = [
      Steps.gate,
      Steps.key,
      Steps.tutorRequest,
      Steps.start,
      Steps.subject,
      Steps.progress,
      Steps.anki,
      Steps.evidence,
      Steps.focus,
      Steps.module,
      Steps.sessions,
      Steps.liveSession,
      Steps.transcript,
    ];
    for (final steps in lists) {
      final icons = {for (final s in steps) stepGlyph(s).icon};
      expect(icons, hasLength(steps.length), reason: '$steps');
    }
  });

  testWidgets('shows the step, what remains and the time so far', (t) async {
    var now = DateTime(2026, 12, 24, 12);
    final track = LoadTrack(Steps.tutorRequest, clock: () => now);
    await pumpScreen(t, StepScreen(track), settle: false);
    expect(find.text('1/5'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('0:00'), findsOneWidget);
    expect(bySpoken('Sending the request'), findsOneWidget);
    expect(find.bySemanticsLabel('Step 1 of 5'), findsOneWidget);
    expect(find.bySemanticsLabel('4 more after this one'), findsOneWidget);

    now = now.add(const Duration(seconds: 65));
    track.at(LoadStep.think);
    await t.pump(const Duration(seconds: 1));
    expect(find.text('4/5'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('1:05'), findsOneWidget);
    expect(find.byIcon(stepGlyph(LoadStep.think).icon), findsOneWidget);
    expect(find.bySemanticsLabel('Waited 1 minute 5 seconds'), findsOneWidget);
    await expectNoWords(t, 'step bar');
  });

  testWidgets('the parts of a step are counted and fill its segment', (
    t,
  ) async {
    final track = LoadTrack(Steps.home)..at(LoadStep.subjects, part: 3, of: 12);
    await pumpScreen(t, StepScreen(track), settle: false);
    expect(find.text('3/12'), findsOneWidget);
    expect(find.bySemanticsLabel('3 of 12 in this step'), findsOneWidget);
    final fills = t
        .widgetList<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        )
        .map((b) => b.value);
    expect(fills, [1, 1, 1, 1, 0.25, ...List.filled(9, 0)]);
  });

  testWidgets('follows another track; a wait without steps paints nothing', (
    t,
  ) async {
    final old = LoadTrack(Steps.request);
    await pumpScreen(t, StepScreen(old), settle: false);
    await pumpScreen(t, StepScreen(LoadTrack(Steps.stats)), settle: false);
    expect(find.text('1/3'), findsOneWidget);
    old.at(LoadStep.claim); // nobody listens any more
    await t.pump();
    expect(find.text('1/3'), findsOneWidget);
    await pumpScreen(t, StepScreen(LoadTrack(const [])), settle: false);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('a request in flight: every phase is a step, no words', (
    t,
  ) async {
    final db = fixtureDb();
    final stream = FakeStream();
    final s = await fixtureServices(db, stream);
    final runner = RequestRunner(s.relay);
    await pumpScreen(
      t,
      Scaffold(
        body: RequestStatusLine(runner, semanticQueued: 'Kept for later'),
      ),
      settle: false,
    );
    expect(find.byType(StepBar), findsNothing);
    final done = runner.run(RequestBody.next('20261012-170448-5b71'));
    await sent(t);
    expect(bySpoken('Kept for later'), findsOneWidget);
    expect(find.text('2/5'), findsOneWidget);
    final path = 'tutor/v1-e2e/requests/${runner.rid}';
    // An unknown phase first: a newer worker has it, so it is taken.
    final known = Phase.values.where((p) => p != Phase.unknown);
    for (final phase in [Phase.unknown, ...known]) {
      final step = Steps.ofPhase(phase) ?? LoadStep.claim;
      stream.emit(
        path,
        RtdbPut('/claim', {
          'by': 'pc',
          'lease_until': 1,
          'attempt': 1,
          'phase': phase.wire,
          'at': 1,
        }),
      );
      await sent(t);
      expect(bySpoken(step.spoken), findsOneWidget, reason: '$phase');
      expect(find.byIcon(stepGlyph(step).icon), findsOneWidget);
      await expectNoWords(t, '$phase');
    }
    stream.emit(
      path,
      const RtdbPut('/result', {
        'ok': true,
        'at': 2,
        'data': <String, Object>{},
      }),
    );
    await sent(t);
    expect(await done, isA<RelayDone>());
    expect(find.byType(StepBar), findsNothing);
    // Here, not in a tear-down: its stream only ends on the test's clock.
    await t.pumpWidget(const SizedBox());
    unawaited(runner.dispose());
    await sent(t);
  });
}
