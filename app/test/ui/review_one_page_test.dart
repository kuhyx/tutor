// A review card always shows on one phone page (360x640 dp, status bar
// hidden, nav bar kept): the largest card the server's height budget
// allows fits with the answer bar, a 40-character code line stays one line,
// and a bigger font shrinks the card (never under 0.8x), then scrolls it.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/card.dart';
import 'package:tutor/ui/card_code.dart';
import 'package:tutor/ui/fit_card.dart';
import 'package:tutor/ui/fit_pages.dart';
import 'package:tutor/ui/review_answer.dart';

import '../support/fit.dart';
import '../support/learn_finders.dart';
import '../support/review_phone.dart';

final String _code = [
  for (var i = 0; i < 10; i++) 'const v$i = '.padRight(40, 'x'),
].join('\n');

/// The largest card the budget allows: front 2 lines, back 3, a 10x40
/// code block, a 3-line excerpt and the source (lines broken by hand so
/// the test font wraps nowhere else).
const _card = StudyCard(
  module: 'stack',
  order: 1,
  front: 'Front one\nFront two',
  back: 'Back one\nBack two\nBack three',
  source: 'https://example.com/a',
  excerpt: 'Quote one\nQuote two\nQuote 3',
  rev: 1,
  origin: 'generated',
);

/// A card with every answer-side field and a memory aid.
const _aided = StudyCard(
  module: 'stack',
  order: 1,
  front: 'Front',
  back: 'Back',
  source: 'https://example.com/a',
  excerpt: 'Quote',
  rev: 1,
  origin: 'generated',
  code: 'let x = 1;',
  mnemonic: 'a[0] is in all n totals, a[n - 1] in 1',
);

StudyCard _withCode(StudyCard c) => StudyCard(
  module: c.module,
  order: c.order,
  front: c.front,
  back: c.back,
  source: c.source,
  excerpt: c.excerpt,
  rev: c.rev,
  origin: c.origin,
  code: _code,
);

Future<void> _reveal(WidgetTester t) async {
  await t.tap(spoken('Show answer (Space)'));
  await t.pumpAndSettle();
}

double _cardScale(WidgetTester t) =>
    t.state<FitCardState>(find.byType(FitCard)).scale;

ScrollPosition _cardScroll(WidgetTester t) => t
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(FitCard),
            matching: find.byType(Scrollable),
          )
          .first, // the card's own; the code's text field has one inside
    )
    .position;

/// One page: no pager anywhere, nothing overflowed.
void _onePage(WidgetTester t) {
  expect(t.takeException(), isNull);
  expect(find.byType(FitPages), findsNothing);
  expect(find.byKey(const ValueKey('fit-next')), findsNothing);
}

void main() {
  setUpAll(() async {
    // The real mono font, so the 40 columns are measured as on the phone.
    final font = File('assets/fonts/RobotoMono-Regular.ttf').readAsBytes();
    final loader = FontLoader('RobotoMono')
      ..addFont(font.then(ByteData.sublistView));
    await loader.load();
  });

  testWidgets('the largest budget card fits one page with the bar', (t) async {
    phone360(t);
    await openCards(t, [_withCode(_card)]);
    expect(find.byType(AppBar), findsNothing);
    await _reveal(t);
    _onePage(t);
    expect(_cardScale(t), 1);
    expect(_cardScroll(t).maxScrollExtent, 0);
    // Line heights in this theme: font size x the Material 3 height (the
    // server's budget uses them); the test engine rounds each line to
    // whole dp, a device does not.
    double h(String text) => t.getSize(find.text(text)).height;
    expect(h('Front one\nFront two'), closeTo(2 * 24 * 1.27, 1.5));
    expect(h('Back one\nBack two\nBack three'), closeTo(3 * 16 * 1.5, 1.5));
    expect(h('"Quote one\nQuote two\nQuote 3"'), closeTo(3 * 16 * 1.43, 1.5));
    // The source link is a text button: the label's line, 14 x 1.5.
    expect(h('example.com'), closeTo(14 * 1.5, 1));
    final code = find.byType(CardCode);
    expect(t.getSize(code).height, closeTo(10 * 16 + 2 * kCardCodePad, 0.01));
    // The card: 344 wide (8 dp body padding), its content 320.
    final card = t.getRect(find.byType(CardFace));
    expect(card.width, 344);
    expect(card.top, 4);
    final bar = t.getRect(find.byType(AnswerBar));
    expect(bar.height, kAnswerBarHeight);
    expect(bar.bottom, 640 - 48 - 4);
    expect(card.bottom, lessThanOrEqualTo(bar.top));
    // 496 dp of content room; this card takes the measured rest.
    expect(bar.top - card.top - 2 * kCardPad, 496);
    expect(card.height - 2 * kCardPad, closeTo(473, 1.5));
    for (final g in ['1 Again', '2 Hard', '3 Good', '4 Easy', 'Flag (F)']) {
      expectReachable(t, spoken(g));
    }
  });

  testWidgets('the mnemonic is the first thing on the answer side', (t) async {
    phone360(t);
    await openCards(t, [_aided]);
    final aid = find.text(_aided.mnemonic!);
    expect(aid, findsNothing); // the question side never gives it away
    await _reveal(t);
    _onePage(t);
    // At the very top of the card: nothing on the card starts above it.
    final top = t.getRect(find.byType(CardFace)).top + kCardPad;
    expect(t.getRect(aid).top, closeTo(top, 0.01));
    final order = [
      aid,
      find.text('Front'),
      find.text('Back'),
      find.byType(CardCode),
      find.text('"Quote"'),
      find.text('example.com'),
    ];
    for (var i = 1; i < order.length; i++) {
      expect(
        t.getRect(order[i]).top,
        greaterThanOrEqualTo(t.getRect(order[i - 1]).bottom),
      );
    }
  });

  testWidgets('no or a blank mnemonic: the front stays at the top', (t) async {
    phone360(t);
    const plain = StudyCard(
      module: 'stack',
      order: 1,
      front: 'Front',
      back: 'Back',
      source: 'https://example.com/a',
      excerpt: 'Quote',
      rev: 1,
      origin: 'generated',
      mnemonic: '',
    );
    await openCards(t, [plain]);
    await _reveal(t);
    final top = t.getRect(find.byType(CardFace)).top + kCardPad;
    expect(t.getRect(find.text('Front')).top, closeTo(top, 0.01));
  });

  testWidgets('a 40-character code line is one line; 41 wraps', (t) async {
    phone360(t);
    final line40 = 'x' * kCardCodeColumns;
    await openCards(t, [
      StudyCard(
        module: 'm',
        order: 1,
        front: 'F',
        back: 'B',
        source: 'https://example.com',
        excerpt: 'E',
        rev: 1,
        origin: 'generated',
        code: '$line40\n${line40}y',
      ),
    ]);
    await _reveal(t);
    final text = t.widget<SelectableText>(
      find.descendant(
        of: find.byType(CardCode),
        matching: find.byType(SelectableText),
      ),
    );
    // RobotoMono: 0.6 em a character, 293 dp of text (296 less the caret).
    expect(text.style!.fontSize, closeTo(12.20, 0.02));
    expect(text.textScaler, TextScaler.noScaling);
    final box = t.getSize(find.byType(CardCode)).height - 2 * kCardCodePad;
    expect(box, closeTo(3 * kCardCodeLine, 0.01)); // 40: 1 line, 41: 2
  });

  testWidgets('wide: the code keeps the phone size', (t) async {
    final style = cardCodeStyle(900);
    final phone = cardCodeStyle(293);
    expect(style.fontSize, phone.fontSize);
    expect(style.fontSize! * style.height!, closeTo(kCardCodeLine, 0.001));
    final narrow = cardCodeStyle(250, shrink: 0.9);
    expect(narrow.fontSize, closeTo(phone.fontSize! * 250 / 293 * 0.9, 1e-9));
  });

  testWidgets('font 1.3: the card text shrinks a little, one page', (t) async {
    phone360(t, scale: 1.3);
    await openCards(t, [_withCode(_card)]);
    await _reveal(t);
    _onePage(t);
    final f = _cardScale(t);
    expect(f, lessThan(1));
    expect(f, greaterThanOrEqualTo(kMinCardScale));
    expect(_cardScroll(t).maxScrollExtent, 0);
    // The bar is not shrunk.
    expect(t.getRect(find.byType(AnswerBar)).height, kAnswerBarHeight);
  });

  testWidgets('font 3: shrunk to 0.8, then the card scrolls inside', (t) async {
    phone360(t, scale: 3);
    const short = StudyCard(
      module: 'stack',
      order: 2,
      front: 'Short',
      back: 'B',
      source: 'https://example.com',
      excerpt: 'E',
      rev: 1,
      origin: 'generated',
    );
    await openCards(t, [_withCode(_card), short]);
    await _reveal(t);
    _onePage(t);
    expect(_cardScale(t), kMinCardScale);
    expect(_cardScroll(t).maxScrollExtent, greaterThan(0));
    expectReachable(t, spoken('3 Good'));
    // The next card starts again at the default size, unscrolled.
    await t.tap(spoken('3 Good'));
    await t.pumpAndSettle();
    expect(find.text('Short'), findsOneWidget);
    expect(_cardScale(t), 1);
  });
}
