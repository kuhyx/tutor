/// Review on the phone the server's height budget is computed for.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/model/card.dart';
import 'package:tutor/review/review_items.dart';
import 'package:tutor/ui/review_screen.dart';

import 'fake_stream.dart';
import 'fit.dart';
import 'ui.dart';

/// The phone the server's budget is computed for: 360x640 dp, no status
/// bar, a 48 dp nav bar.
void phone360(WidgetTester t, {double scale = 1}) {
  t.view
    ..physicalSize = const Size(360, 640)
    ..devicePixelRatio = 1
    ..padding = const FakeViewPadding(bottom: 48);
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

ReviewItem _item(String id, StudyCard card) => ReviewItem(
  subject: 'leetcode-typescript',
  subjectTitle: 'LeetCode TypeScript',
  cardId: id,
  card: card,
);

/// Opens Review on [cards] (a gate review titled "Stack and queue").
Future<void> openCards(WidgetTester t, List<StudyCard> cards) async {
  final s = await fixtureServices(fixtureDb(), FakeStream());
  await pumpFit(
    t,
    ReviewScreen(
      services: s,
      gate: GateReview(
        subject: 'leetcode-typescript',
        title: 'Stack and queue',
        items: [for (final (i, c) in cards.indexed) _item('c$i', c)],
      ),
    ),
  );
}
