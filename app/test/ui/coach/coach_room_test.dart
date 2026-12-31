// The tightest coach chat: keyboard up, statement open, snippet pinned.
// Nothing overflows, every pager that shows has its full height, and the
// thread keeps a line of text; the statement gives way for it.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/ui/fit_pages.dart';

import '../../coach/coach_fixtures.dart';
import '../../support/fit.dart';
import 'coach_support.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

void _expectRoom(WidgetTester t) {
  for (final e in find.byType(FitPages).evaluate()) {
    final pages = find.byElementPredicate((x) => x == e);
    final next = find.descendant(of: pages, matching: _key('fit-next'));
    final height = (e.renderObject! as RenderBox).size.height;
    if (next.evaluate().isEmpty) continue;
    expect(height, greaterThanOrEqualTo(kFitPagerHeight), reason: 'pager cut');
  }
}

Future<void> chatWithPin(WidgetTester t, CoachRig rig, double scale) async {
  await rig.open(
    t,
    first: {
      ...openData,
      'statement_md': 'Find two numbers that add up to `target`. ' * 30,
    },
  );
  pixelView(t, scale: scale);
  for (var i = 0; i < 4; i++) {
    await rig.say(t, 'turn $i');
    await rig.reply(t, turnData);
  }
  await t.pumpAndSettle();
  expect(find.byIcon(Icons.expand_less), findsOneWidget);
  expect(_key('pinned'), findsOneWidget);
}

Future<void> typing(WidgetTester t, double scale, double height) async {
  await t.tap(_key('answer'));
  pixelView(t, scale: scale, keyboard: height);
  await t.pumpAndSettle();
  _expectRoom(t);
  expectFits(t, state: 'pin + keyboard $height');
  expectReachable(t, _key('unpin'), state: 'keyboard');
  expectReachable(t, _key('send'), state: 'keyboard');
}

void main() {
  final rig = CoachRig();

  fitTest('Coach chat, statement and pin, keyboard', (t, scale) async {
    await chatWithPin(t, rig, scale);
    // The page has no bar, so it takes that much more keyboard to fold.
    await typing(t, scale, fitKeyboard + kToolbarHeight);
    // No room for the statement's body: its title stays, folded; a tap
    // keeps it open for when there is room again.
    expectReachable(t, _key('statement-header'), state: 'keyboard');
    expect(find.byIcon(Icons.expand_more), findsOneWidget);
    await t.tap(_key('statement-header'));
    await t.pumpAndSettle();
    pixelView(t, scale: scale);
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.expand_less), findsOneWidget);
  });

  fitTest('Coach chat, statement and pin, tall keyboard', (t, scale) async {
    await chatWithPin(t, rig, scale);
    await typing(t, scale, 430 + kToolbarHeight);
    // Not even the title: the thread takes all there is.
    expect(_key('statement-header'), findsNothing);
  });
}
