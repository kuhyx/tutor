// The retained gate in the app (kuhy, 2026-12-06): while a finished
// subject's card is due, Home's main button reviews those cards (any
// subject's due card makes Review the main one, 2026-12-13), the PC's
// refusal (`retained_due`, `subject/card` keys in `gate_cards`) opens their
// review inline, read mode offers them instead of new cards, and the outage
// chooser sends to them first.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/drill/read_models.dart';
import 'package:tutor/home/catalog.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/relay/blocked.dart';
import 'package:tutor/session/fallback_route.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/ui/home_screen.dart';
import 'package:tutor/ui/read_screen.dart';
import 'package:tutor/ui/review_screen.dart';
import 'package:tutor/ui/session/session_screen.dart';
import 'package:tutor/widgets/spoken_label.dart';

import '../support/fake_rtdb.dart';
import '../support/fake_stream.dart';
import '../support/label_finders.dart';
import '../support/ui.dart';

final int _month = DateTime.now().millisecondsSinceEpoch - 30 * 86400000;

/// The fixture plus `taste`, a finished subject (or one in [status]) whose
/// card x was taught a month ago (so it is due now, whatever the clock).
Future<(FakeRtdb, FakeStream, TutorServices)> _setUp({
  String status = 'completed',
  String id = 'taste',
}) async {
  final db = fixtureDb();
  db.root = setAt(db.root, 'tutor/v1-e2e/subjects/$id', {
    'meta': {
      'title': 'Product taste',
      'goal': 'taste',
      'status': status,
      'created': 1,
      'plan_rev': 1,
      'rev': 1,
      'origin': 'generated',
    },
    'cards': {
      'x': {
        'module': 't',
        'order': 1,
        'front': 'What is taste?',
        'back': 'Knowing what is good.',
        'source': 'https://paulgraham.com/taste.html',
        'excerpt': 'taste is knowing what is good',
        'requires': <String>[],
        'rev': 1,
        'origin': 'generated',
        'created': 1,
        'suspended': false,
      },
    },
  });
  final stream = FakeStream();
  final s = await fixtureServices(db, stream);
  await Catalog(client: db.client(), kv: s.kv).fetch(id);
  await s.events.record(TaughtEvent(subject: id, card: 'x', at: _month));
  return (db, stream, s);
}

// A request in flight spins forever: pump a while instead of settling.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

const _x = 'tutor/v1-e2e/subjects/taste/cards/x';

/// The PC's refusal of the car's next card while taste/x is due.
const Map<String, Object> _held = {
  'subject_id': 'car',
  'subject_title': 'How a car works',
  'next': 'reviews_due',
  'due_at': 1,
  'retained_due': 1,
  'gate_cards': ['taste/x'],
  'gate_unchecked': <String>[],
  'writing': false,
};

/// Opens the car Session and answers its request with [_held].
Future<void> _refuse(
  WidgetTester t,
  FakeRtdb db,
  FakeStream stream,
  TutorServices s,
) async {
  await pumpScreen(
    t,
    SessionScreen(
      services: s,
      subject: 'car',
      resume: true,
      now: () => DateTime.fromMillisecondsSinceEpoch(fixtureNow),
    ),
    settle: false,
  );
  await sent(t);
  await answer(
    t,
    db,
    stream,
    code: 'no_card_left',
    extra: _held,
    settle: false,
  );
  await _settle(t);
}

/// Flags taste/x at rev 1, on this device.
Future<void> _flagX(TutorServices s) => s.events.record(
  FlagEvent(
    subject: 'taste',
    card: 'x',
    at: _month + 1000,
    rev: 1,
    reason: 'too much at once',
  ),
);

void main() {
  test("the refusal: how many finished subjects' cards hold it", () {
    final one = Blocked.fromResult({
      'next': 'reviews_due',
      'retained_due': 1,
      'gate_cards': ['taste/x'],
    });
    expect(one.retainedDue, 1);
    expect(one.gated, isTrue);
    expect(one.text(), 'Review the 1 due card first.');
    final two = Blocked.fromResult({'code': 'locked', 'retained_due': 2});
    expect(two.text(), 'Review the 2 due cards first.');
    expect(Blocked.fromResult(const {}).retainedDue, 0);
  });

  test('read mode: an empty reply may say the retained gate holds it', () {
    final held = ReadNext.fromJson({'empty': true, 'retained_due': 3});
    expect((held as ReadEmpty).retainedDue, 3);
    final empty = ReadNext.fromJson({'empty': true});
    expect((empty as ReadEmpty).retainedDue, 0);
  });

  test('the outage chooser: finished subjects first', () {
    expect(
      chooseFallback(retained: 1, due: 1, readable: true, taught: true),
      FallbackRoute.retained,
    );
  });

  testWidgets("outage: a finished subject's due card beats any scope", (
    t,
  ) async {
    final (db, _, s) = await _setUp();
    final out = <FallbackRoute>[];
    await pumpScreen(
      t,
      Builder(
        builder: (context) => IconButton(
          icon: const Icon(Icons.play_arrow),
          onPressed: () async =>
              out.add(await decideFallback(s, subject: 'garden')),
        ),
      ),
    );
    await t.tap(find.byType(IconButton));
    await t.pumpAndSettle();
    expect(out, [FallbackRoute.retained]);
    expect(db.root.toString().contains('read_next'), isFalse);
  });

  testWidgets('Home: the main button reviews the finished subjects', (t) async {
    final (_, _, s) = await _setUp();
    await pumpScreen(t, HomeScreen(services: s, onSignedOut: () {}));
    final button = glyphsLabelled('Review retained cards (1)');
    expect(button, findsOneWidget);
    expect(t.widget<GlyphButton>(button).filled, isTrue);
    // The session button stays, no longer the main one.
    final session = glyphsLabelled('Continue session');
    expect(t.widget<GlyphButton>(session).filled, isFalse);
    await t.tap(button);
    await t.pumpAndSettle();
    final review = t.widget<ReviewScreen>(find.byType(ReviewScreen));
    expect(review.retained, isTrue);
    expect(find.text('What is taste?'), findsOneWidget);
  });

  testWidgets('Home: nothing due in a finished subject, no such button', (
    t,
  ) async {
    final s = await fixtureServices(fixtureDb(), FakeStream());
    await pumpScreen(t, HomeScreen(services: s, onSignedOut: () {}));
    expect(glyphsLabelled('Review retained cards (1)'), findsNothing);
    final session = glyphsLabelled('Continue session');
    expect(t.widget<GlyphButton>(session).filled, isTrue);
  });

  testWidgets("Home: any subject's due card makes Review the main button", (
    t,
  ) async {
    final (_, _, s) = await _setUp(status: 'active');
    await pumpScreen(t, HomeScreen(services: s, onSignedOut: () {}));
    expect(glyphsLabelled('Review retained cards (1)'), findsNothing);
    Finder button(String label) => find.byWidgetPredicate(
      (w) => w is GlyphButton && w.semanticLabel == label,
    );
    // Home's Review and the subject tile's: Home's is the filled one.
    final review = t.widgetList<GlyphButton>(button('Review (1 due)'));
    expect(review.where((b) => b.filled), hasLength(1));
    final session = button('Continue session');
    expect(t.widgetList<GlyphButton>(session).any((b) => b.filled), isFalse);
  });

  testWidgets("Home: the lock's LeetCode cards never lead", (t) async {
    final (_, _, s) = await _setUp(
      status: 'active',
      id: 'leetcode-easy-algorithms-in-typescript',
    );
    await pumpScreen(t, HomeScreen(services: s, onSignedOut: () {}));
    Finder button(String label) => find.byWidgetPredicate(
      (w) => w is GlyphButton && w.semanticLabel == label,
    );
    final review = t.widgetList<GlyphButton>(button('Review (1 due)'));
    expect(review, isNotEmpty);
    expect(review.where((b) => b.filled), isEmpty);
    final session = button('Continue session');
    expect(t.widgetList<GlyphButton>(session).any((b) => b.filled), isTrue);
  });

  testWidgets("a retained refusal opens those cards' review inline", (t) async {
    final (db, stream, s) = await _setUp();
    await _refuse(t, db, stream, s);
    expect(controlByLabel('Review: Product taste'), findsOneWidget);
    expect(find.text('What is taste?'), findsOneWidget);
  });

  // kuhy, 2026-12-24: "no matter what button i click it thinks and then it
  // does nothing": the due card was flagged here, then rewritten on the PC.
  testWidgets('a flagged card the PC rewrote opens, newest text', (t) async {
    final (db, stream, s) = await _setUp();
    await _flagX(s);
    db.root = setAt(db.root, '$_x/rev', 2);
    db.root = setAt(db.root, '$_x/front', 'Taste, rewritten?');
    await _refuse(t, db, stream, s);
    expect(controlByLabel('Review: Product taste'), findsOneWidget);
    expect(find.text('Taste, rewritten?'), findsOneWidget);
  });

  testWidgets('nothing to open even so: it names the subject that waits', (
    t,
  ) async {
    final (db, stream, s) = await _setUp();
    await _flagX(s); // the PC has not seen the flag yet
    await _refuse(t, db, stream, s);
    expect(find.text('Product taste'), findsNothing); // asked once more
    await answer(
      t,
      db,
      stream,
      code: 'no_card_left',
      extra: _held,
      settle: false,
    );
    await _settle(t);
    expect(controlByLabel('Review: Product taste'), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Product taste'), findsOneWidget);
  });

  testWidgets('read mode held: one glyph opens the due queue', (t) async {
    final (db, stream, s) = await _setUp();
    await pumpScreen(t, ReadScreen(services: s), settle: false);
    await answer(t, db, stream, data: const {'empty': true, 'retained_due': 1});
    final glyph = glyphsLabelled(
      'Review due cards (1): the finished subjects come first',
    );
    expect(glyph, findsOneWidget);
    await t.tap(glyph);
    await t.pumpAndSettle();
    expect(t.widget<ReviewScreen>(find.byType(ReviewScreen)).retained, isFalse);
    expect(find.text('What is taste?'), findsOneWidget);
  });
}
