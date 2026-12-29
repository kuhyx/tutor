// A card's drawing: on the side it belongs to, in the room the text leaves on
// a phone page, and off the card in the Editor.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/ui/card_drawing.dart';
import 'package:tutor/ui/editor_screen.dart';
import 'package:tutor/ui/fit_card.dart';
import 'package:tutor/ui/review_answer.dart';
import 'package:tutor/ui/session/figure_painter.dart';
import 'package:tutor/ui/session/shader_view.dart';

import '../support/card_drawings.dart';
import '../support/fake_stream.dart';
import '../support/label_finders.dart';
import '../support/learn_finders.dart';
import '../support/review_phone.dart';
import '../support/ui.dart';

final Finder _picture = find.byWidgetPredicate(
  (w) => w is CustomPaint && w.painter is FigurePainter,
);

Future<void> _reveal(WidgetTester t) async {
  await t.tap(spoken('Show answer (Space)'));
  await t.pumpAndSettle();
}

/// The text scale found, and how far the card scrolls.
(double, double) _fit(WidgetTester t) => (
  t.state<FitCardState>(find.byType(FitCard)).scale,
  t
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(FitCard),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position
      .maxScrollExtent,
);

String _lines(int n) => [for (var i = 0; i < n; i++) 'line $i'].join('\n');

void main() {
  testWidgets('a back drawing waits for the answer, a front one stays', (
    t,
  ) async {
    phone360(t);
    await openCards(t, [
      drawnCard({'side': 'back', 'figure': square}),
    ]);
    expect(find.byType(CardDrawing), findsNothing);
    await _reveal(t);
    final drawing = t.getRect(find.byType(CardDrawing));
    final (back, quote) = (find.text('Back'), find.text('"Quote"'));
    expect(drawing.top, greaterThanOrEqualTo(t.getRect(back).bottom));
    expect(drawing.bottom, lessThan(t.getRect(quote).top));
    expect(t.getSize(_picture).height, inExclusiveRange(200, 304));
    expect(_fit(t).$1, 1);
    expect(_fit(t).$2, lessThan(1));
  });

  testWidgets('a front drawing stands under the question on both sides', (
    t,
  ) async {
    phone360(t);
    await openCards(t, [
      drawnCard({'side': 'front', 'figure': square}),
    ]);
    expect(find.byType(CardDrawing), findsOneWidget);
    await _reveal(t);
    final drawing = t.getRect(find.byType(CardDrawing));
    expect(drawing.bottom, lessThan(t.getRect(find.text('Back')).top));
  });

  testWidgets('the picture gives way to the text, down to its floor', (
    t,
  ) async {
    phone360(t);
    final visual = {'side': 'back', 'figure': square};
    await openCards(t, [drawnCard(visual, back: _lines(4))]);
    await _reveal(t);
    final height = t.getSize(_picture).height;
    expect(height, inExclusiveRange(kMinDrawing, 304));
    expect(_fit(t).$1, 1);
    expect(_fit(t).$2, lessThan(1));
    final page = t.getRect(find.byType(FitCard));
    expect(t.getRect(find.byType(CardFace)).bottom, closeTo(page.bottom, 1));
  });

  testWidgets('no room left: the text keeps its size and the card scrolls', (
    t,
  ) async {
    phone360(t);
    final visual = {'side': 'back', 'figure': square};
    await openCards(t, [drawnCard(visual, back: _lines(14))]);
    await _reveal(t);
    expect(t.getSize(_picture).height, kMinDrawing);
    expect(_fit(t).$1, 1);
    expect(_fit(t).$2, greaterThan(50));
    // In another room the same card finds its fit again.
    t.view.physicalSize = const Size(360, 700);
    await t.pumpAndSettle();
    expect(_fit(t).$1, 1);
  });

  testWidgets('a shader shown as its code never hides the card', (t) async {
    phone360(t);
    final source = 'void main() {\n${_lines(30)}\n}';
    await openCards(t, [
      drawnCard({
        'side': 'back',
        'shader': {'title': 'red', 'source': source},
      }),
    ]);
    await _reveal(t);
    expect(find.byType(ShaderView), findsOneWidget);
    expect(_fit(t).$1, 1);
    // Not painted, nothing to hit: the page waits for a fit that never comes.
    expect(t.getSize(find.byType(CardFace)).height, greaterThan(500));
    expect(t.state<FitCardState>(find.byType(FitCard)).settled, isTrue);
  });

  testWidgets('the Editor shows the drawing and takes it off', (t) async {
    final db = fixtureDb();
    final stream = FakeStream();
    final s = await fixtureServices(db, stream);
    await pumpScreen(
      t,
      EditorScreen(services: s, subject: 'car'),
      size: const Size(800, 1600),
    );
    await t.tap(find.text('The four-stroke engine'));
    await t.pumpAndSettle();
    await t.tap(find.text('What does the crankshaft do?'));
    await t.pumpAndSettle();
    expect(find.byType(CardDrawing), findsOneWidget);
    await t.tap(controlByLabel('Take the drawing off'));
    await t.pumpAndSettle();
    expect(find.byType(CardDrawing), findsNothing);
    await t.tap(spoken('Save card'));
    await sent(t);
    final edit = await answer(t, db, stream, data: {'card': 'eng-crank'});
    expect(edit['body'], containsPair('visual', ''));
  });
}
