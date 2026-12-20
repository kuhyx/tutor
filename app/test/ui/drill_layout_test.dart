// Drill on one phone page (360x640 dp, status bar hidden, nav bar kept):
// the largest question the PC's drill budget allows (`tutor/drill_fit.py`,
// the `drill` vector of contract/card_fit.json) shows its front and all
// four options, then the right option, excerpt, source and Next, at the
// default size with no pager and nothing scrolled (C17, kuhy 2026-12-11).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/drill/anki_sync.dart';
import 'package:tutor/ui/drill_parts.dart';
import 'package:tutor/ui/fit_card.dart';
import 'package:tutor/ui/fit_pages.dart';
import 'package:tutor/ui/review_screen.dart';

import '../support/drill.dart';
import '../support/fake_rtdb.dart';
import '../support/fake_stream.dart';
import '../support/fit.dart';
import '../support/learn_finders.dart';
import '../support/review_phone.dart';
import '../support/ui.dart';

Map<String, dynamic> _vector() {
  // `flutter test` runs from app/; the contract dir is the repo root's.
  final here = Directory.current.path;
  final root = here.endsWith('/app') ? Directory.current.parent.path : here;
  final raw = File('$root/contract/card_fit.json').readAsStringSync();
  return (jsonDecode(raw) as Map<String, dynamic>)['drill']
      as Map<String, dynamic>;
}

/// Opens Drill on the 360x640 phone with the Anki sync (Android's 48 dp
/// header) and the Claude-out pill, and asks the largest question.
Future<(FakeRtdb, FakeStream, Map<String, dynamic>)> _open(
  WidgetTester t, {
  double scale = 1,
}) async {
  phone360(t, scale: scale);
  final v = _vector();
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
  final options = [
    v['right'] as String,
    ...(v['wrong'] as List).cast<String>(),
  ];
  await answer(
    t,
    db,
    stream,
    data: {
      ...drillQuestion(
        front: v['front'] as String,
        unavailable: {'until': kResetsAt, 'reason': 'limit'},
      ),
      'options': options,
    },
  );
  return (db, stream, v);
}

double _scale(WidgetTester t) =>
    t.state<FitCardState>(find.byType(FitCard)).scale;

double _scrollable(WidgetTester t) => t
    .state<ScrollableState>(
      find.descendant(
        of: find.byType(FitCard),
        matching: find.byType(Scrollable),
      ),
    )
    .position
    .maxScrollExtent;

void _onePage(WidgetTester t) {
  expect(t.takeException(), isNull);
  expect(find.byType(FitPages), findsNothing);
  expect(find.byKey(const ValueKey('fit-next')), findsNothing);
  expect(_scale(t), 1);
  expect(_scrollable(t), 0);
}

void main() {
  testWidgets('the largest drill question: four options on one page', (
    t,
  ) async {
    final (db, stream, v) = await _open(t);
    expect(find.byType(AppBar), findsNothing);
    expect(spoken('Sync Anki & credit'), findsOne);
    expect(spokenHas('Claude limit'), findsOne);
    _onePage(t);
    // The heights the server's estimate counts (drill_fit.py).
    final header = find.byType(FitCard);
    expect(t.getRect(header).top, closeTo(4 + 48 + 4, 0.5)); // HEADER row
    final front = t.getSize(find.byType(Card).first).height;
    // titleLarge 24 x 1.27 a line (FRONT_STYLE); the test engine rounds
    // each line to whole dp.
    expect(front, closeTo(3 * 24 * 1.27 + 2 * kDrillFrontPad, 2));
    final options = find.byType(OutlinedButton);
    expect(options, findsNWidgets(4));
    for (final e in options.evaluate()) {
      final f = find.byWidget(e.widget);
      expectReachable(t, f);
      // Its lines of bodyMedium (14/20) + 2 x OPTION_PAD.
      final label = find.descendant(of: f, matching: find.byType(RichText));
      final text = t.widget<RichText>(label.first).text.toPlainText();
      final lines = '\n'.allMatches(text).length + 1;
      expect(t.getSize(f).height, closeTo(lines * 14 * 1.43 + 2 * 8, 1.5));
      // OPTION_STYLE's 38 characters a line assume >= 288 dp of text.
      expect(t.getSize(label.first).width, greaterThanOrEqualTo(288));
    }
    // The page holds the estimate's question height with room to spare.
    final last = t.getRect(options.last);
    expect(
      last.bottom - t.getRect(header).top,
      lessThanOrEqualTo((v['question_height'] as int) + 4),
    );
    expect(last.bottom, lessThanOrEqualTo(640 - 48 - 4));

    await t.tap(find.text((v['wrong'] as List).cast<String>().first));
    await sent(t);
    await answer(
      t,
      db,
      stream,
      data: {
        ...drillGrade(0),
        'answer_index': 0,
        'excerpt': v['excerpt'],
        'source': v['source'],
      },
    );
    _onePage(t);
    expect(spoken('Not quite'), findsOne);
    expect(find.text(v['right'] as String), findsOne);
    expect(find.byType(OutlinedButton), findsNothing);
    expect(find.byType(FilledButton), findsNWidgets(2)); // right one + Next
    expectReachable(t, find.text('example.com'));
    final next = spoken('Next (Space)');
    expectReachable(t, next);
    expect(t.getRect(next).bottom, lessThanOrEqualTo(640 - 48 - 4));
    expect(
      t.getRect(find.text('example.com')).bottom,
      lessThanOrEqualTo(t.getRect(next).top),
    );
  });

  testWidgets('font 1.3: shrinks a little; font 3: scrolls; never pages', (
    t,
  ) async {
    await _open(t, scale: 1.3);
    expect(t.takeException(), isNull);
    expect(find.byType(FitPages), findsNothing);
    expect(_scale(t), lessThan(1));
    expect(_scale(t), greaterThanOrEqualTo(kMinCardScale));
    expect(_scrollable(t), 0);
  });

  testWidgets('font 3: shrunk to 0.8, then the question scrolls inside', (
    t,
  ) async {
    await _open(t, scale: 3);
    expect(t.takeException(), isNull);
    expect(find.byType(FitPages), findsNothing);
    expect(_scale(t), kMinCardScale);
    expect(_scrollable(t), greaterThan(0));
  });
}
