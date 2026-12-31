// The slim Review screen (kuhy, 2026-12-10): on a phone no status bar, no
// app bar, no subject name or count on screen (spoken only), back is the
// system swipe; the one-row answer bar; the wide layout keeps its app bar
// and Esc; Drill lives in Home's menu with the same chrome.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/drill/anki_sync.dart';
import 'package:tutor/model/card.dart';
import 'package:tutor/model/grade.dart';
import 'package:tutor/review/review_session.dart';
import 'package:tutor/ui/drill_parts.dart';
import 'package:tutor/ui/home_screen.dart';
import 'package:tutor/ui/review_answer.dart';
import 'package:tutor/ui/review_screen.dart';

import '../support/drill.dart';
import '../support/fake_stream.dart';
import '../support/fit.dart';
import '../support/learn_finders.dart';
import '../support/review_phone.dart';
import '../support/ui.dart';

StudyCard _card(String front) => StudyCard(
  module: 'stack',
  order: 1,
  front: front,
  back: 'Back',
  source: 'https://example.com',
  excerpt: 'Quote',
  rev: 1,
  origin: 'generated',
);

/// SystemChrome system-UI calls, in order (fake platform channel).
List<MethodCall> _recordChrome(WidgetTester t) {
  final calls = <MethodCall>[];
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method.startsWith('SystemChrome.setEnabledSystemUI')) {
        calls.add(call);
      }
      return null;
    },
  );
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return calls;
}

/// A screen that opens [screen] on a tap: something to go back to.
Widget _opener(Widget screen) => Builder(
  builder: (context) => Scaffold(
    body: Center(
      child: IconButton(
        key: const ValueKey('open'),
        icon: const Icon(Icons.play_arrow),
        onPressed: () =>
            Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => screen)),
      ),
    ),
  ),
);

Future<ReviewScreen> _gate(List<StudyCard> cards) async => ReviewScreen(
  services: await fixtureServices(fixtureDb(), FakeStream()),
  gate: GateReview(
    subject: 'leetcode-typescript',
    title: 'Stack and queue',
    items: [
      for (final (i, c) in cards.indexed)
        ReviewItem(
          subject: 'leetcode-typescript',
          subjectTitle: 'LeetCode TypeScript',
          cardId: 'c$i',
          card: c,
        ),
    ],
  ),
);

void _centredAt(WidgetTester t, Finder f, double x) =>
    expect(t.getCenter(f).dx, closeTo(x, 0.5));

void main() {
  testWidgets('phone: no bars, no name, no count; spoken name; swipe back', (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    final calls = _recordChrome(t);
    phone360(t);
    await pumpFit(t, _opener(await _gate([_card('One'), _card('Two')])));
    await t.tap(find.byKey(const ValueKey('open')));
    await t.pumpAndSettle();
    expect(find.byType(ReviewScreen), findsOneWidget);
    // The status bar hides, the nav bar stays.
    expect(calls.last.method, 'SystemChrome.setEnabledSystemUIOverlays');
    expect(calls.last.arguments, ['SystemUiOverlay.bottom']);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(BackButton), findsNothing);
    expect(find.byIcon(Icons.replay), findsNothing);
    expect(find.byIcon(Icons.quiz_outlined), findsNothing);
    expect(find.textContaining('Stack and queue'), findsNothing);
    expect(find.textContaining('LeetCode'), findsNothing);
    expect(find.text('2'), findsNothing);
    expect(screenSpoken('Review: Stack and queue, 2 left'), findsOneWidget);
    expect(find.bySemanticsLabel('Review: Stack and queue, 2 left'), findsOne);
    // The card starts at the top of the screen.
    expect(t.getRect(find.byType(CardFace)).top, 4);
    // The system back (edge swipe): Home again, the status bar back.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byType(ReviewScreen), findsNothing);
    expect(calls.last.method, 'SystemChrome.setEnabledSystemUIMode');
    expect(calls.last.arguments, 'SystemUiMode.edgeToEdge');
    semantics.dispose();
  });

  testWidgets('question side: one 48 dp row, Flag left, the eye centred', (
    t,
  ) async {
    phone360(t);
    await openCards(t, [_card('One')]);
    final bar = t.getRect(find.byType(AnswerBar));
    expect(bar.height, kQuestionBarHeight);
    expect(bar.bottom, 640 - 48 - 4);
    final eye = find.byType(FilledButton);
    _centredAt(t, eye, 180);
    expect(t.getSize(eye).width, 96);
    final flag = t.getRect(spoken('Flag (F)'));
    expect(flag.width, 48);
    expect(flag.left, 8);
    expect(t.getCenter(spoken('Flag (F)')).dy, closeTo(bar.center.dy, 0.5));
    // Tapping the flag asks for a reason; the eye reveals.
    await t.tap(spoken('Flag (F)'));
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await t.tapAt(const Offset(5, 5)); // outside the dialog
    await t.pumpAndSettle();
    await t.tap(spoken('Show answer (Space)'));
    await t.pumpAndSettle();
    expect(spoken('2 Good'), findsOne);
  });

  testWidgets('answer side: Undo | 1 2 | Flag in one row at 360 dp', (t) async {
    phone360(t);
    await openCards(t, [_card('One'), _card('Two')]);
    await t.tap(spoken('Show answer (Space)'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(spoken('Back'), findsNothing); // nothing to undo: slot kept
    _centredAt(t, gradeButton(Grade.again), 180 - 50);
    _centredAt(t, gradeButton(Grade.good), 180 + 50);
    await t.tap(spoken('2 Good'));
    await t.pumpAndSettle();
    expect(find.text('Two'), findsOne);
    await t.tap(spoken('Show answer (Space)'));
    await t.pumpAndSettle();
    final bar = t.getRect(find.byType(AnswerBar));
    expect(bar.height, kAnswerBarHeight);
    final order = [
      spoken('Back'),
      for (final g in Grade.choices) gradeButton(g),
      spoken('Flag (F)'),
    ];
    final rects = [for (final f in order) t.getRect(f)];
    for (var i = 1; i < rects.length; i++) {
      expect(rects[i].left, greaterThanOrEqualTo(rects[i - 1].right));
      // One row: every control shares the row's centre line.
      expect(rects[i].center.dy, closeTo(rects[0].center.dy, 0.5));
    }
    expect(rects.first.left, greaterThanOrEqualTo(12));
    expect(rects.last.right, lessThanOrEqualTo(360 - 12));
    expect(t.getSize(gradeButton(Grade.good)).width, 96);
    // Drawn as high as every button; the tap area is 48.
    final face = find.descendant(
      of: gradeButton(Grade.good),
      matching: find.byType(Material),
    );
    expect(t.getSize(face.first).height, 32);
    expect(rects.first.width, 48);
    // Undo: the earlier rating's small mark sits above its button.
    await t.tap(spoken('Back'));
    await t.pumpAndSettle();
    expect(find.text('One'), findsOne);
    final mark = t.getRect(spoken('Earlier: Good'));
    expect(mark.height, 12);
    expect(
      mark.bottom,
      lessThanOrEqualTo(t.getRect(gradeButton(Grade.good)).top),
    );
    _centredAt(
      t,
      spoken('Earlier: Good'),
      t.getCenter(gradeButton(Grade.good)).dx,
    );
    expect(t.getRect(find.byType(AnswerBar)).height, kAnswerBarHeight);
    expect(t.takeException(), isNull);
  });

  testWidgets('focus check-in card: the same bar, no Flag or Undo', (t) async {
    phone360(t);
    final s = await fixtureServices(fixtureDb(), FakeStream());
    final run = ReviewSession(
      items: [
        ReviewItem(
          subject: 'car',
          subjectTitle: 'Car',
          cardId: 'c',
          card: _card('One'),
        ),
      ],
      events: s.events,
    );
    addTearDown(run.dispose);
    await pumpFit(
      t,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: ListenableBuilder(
              listenable: run,
              builder: (_, _) => AnswerBar(run, onFlag: null),
            ),
          ),
        ),
      ),
    );
    expect(spoken('Flag (F)'), findsNothing);
    _centredAt(t, find.byType(FilledButton), 180);
    expect(t.getSize(find.byType(AnswerBar)).height, kQuestionBarHeight);
    run.reveal();
    await t.pumpAndSettle();
    expect(spoken('Flag (F)'), findsNothing);
    expect(spoken('Back'), findsNothing);
    expect(gradeButton(Grade.again), findsOne);
    _centredAt(t, gradeButton(Grade.again), 180 - 50);
    expect(t.getSize(find.byType(AnswerBar)).height, kAnswerBarHeight);
    expect(t.takeException(), isNull);
  });

  testWidgets('wide: a back arrow, no drill toggle; Esc leaves', (t) async {
    final calls = _recordChrome(t);
    final screen = await _gate([_card('One')]);
    await pumpScreen(t, _opener(screen));
    await t.tap(find.byKey(const ValueKey('open')));
    await t.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    // A window has no system back: the arrow is drawn.
    expect(find.byType(BackButton), findsOneWidget);
    expect(spoken('Review: Stack and queue'), findsOneWidget);
    expect(spoken('Drill'), findsNothing);
    expect(find.byIcon(Icons.quiz_outlined), findsNothing);
    expect(calls, isEmpty); // the status bar is left alone
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(ReviewScreen), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets("Home's menu opens Drill: no bars, swipe back", (t) async {
    final calls = _recordChrome(t);
    phone360(t);
    final s = await fixtureServices(fixtureDb(), FakeStream());
    await pumpFit(t, HomeScreen(services: s, onSignedOut: () {}));
    await t.tap(find.byIcon(Icons.more_vert));
    await t.pumpAndSettle();
    final entry = find.descendant(
      of: find.byType(PopupMenuItem<String>),
      matching: find.byIcon(Icons.touch_app_outlined),
    );
    expect(bySpokenIcon('Drill', entry), isTrue);
    await t.tap(entry);
    await sent(t);
    // The page transition ends: Home (and its app bar) is off stage.
    await t.pump(const Duration(milliseconds: 600));
    final screen = t.widget<ReviewScreen>(find.byType(ReviewScreen));
    expect(screen.drill, isTrue);
    expect(find.byType(AppBar), findsNothing);
    expect(calls.last.arguments, ['SystemUiOverlay.bottom']);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byType(ReviewScreen), findsNothing);
    expect(calls.last.arguments, 'SystemUiMode.edgeToEdge');
  });

  testWidgets('Drill at 360x640: the options and Next on one page', (t) async {
    phone360(t);
    final db = fixtureDb();
    final stream = FakeStream();
    final s = await fixtureServices(db, stream);
    await pumpFit(
      t,
      ReviewScreen(
        services: s,
        drill: true,
        anki: AnkiSync(relay: s.relay, launcher: FakeLauncher()),
      ),
      settle: false,
    );
    await answer(t, db, stream, data: drillQuestion());
    expect(find.byType(AppBar), findsNothing);
    final options = find.byType(DrillOption);
    expect(options, findsWidgets);
    for (final e in options.evaluate()) {
      expectReachable(t, find.byWidget(e.widget));
    }
    await t.tap(find.text('Opens valves'));
    await sent(t);
    await answer(t, db, stream, data: drillGrade(0));
    expect(t.takeException(), isNull);
    expectReachable(t, spoken('Next (Space)'));
    expect(t.getRect(spoken('Next (Space)')).bottom, lessThanOrEqualTo(592));
  });
}

/// Whether the [entry] glyph is spoken [label].
bool bySpokenIcon(String label, Finder entry) =>
    entry.evaluate().map((e) => (e.widget as Icon).semanticLabel).single ==
    label;
