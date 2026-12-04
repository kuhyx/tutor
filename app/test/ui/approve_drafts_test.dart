import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/ui/home_screen.dart';
import 'package:tutor/widgets/spoken_label.dart';

import '../support/fake_stream.dart';
import '../support/label_finders.dart';
import '../support/ui.dart';

void main() {
  testWidgets('Home approves every draft plan, one request each', (t) async {
    final db = fixtureDb();
    db.root = setAt(db.root, 'tutor/v1-e2e/subjects/car/meta/status', 'draft');
    final stream = FakeStream();
    final s = await fixtureServices(db, stream);
    await pumpScreen(t, HomeScreen(services: s, onSignedOut: () {}));
    final button = glyphsLabelled('Approve all 2 draft plans');
    expect(button, findsOneWidget);
    await t.tap(button);
    await sent(t);
    // Off while the run lasts: a second tap cannot start a second run.
    expect(t.widget<GlyphButton>(button).onPressed, isNull);
    final first = await answer(t, db, stream, settle: false);
    await sent(t);
    final second = await answer(t, db, stream);
    expect({first['kind'], second['kind']}, {'plan_approve'});
    expect(
      {first['body'], second['body']},
      {
        {'subject': 'garden', 'plan_rev': 1},
        {'subject': 'car', 'plan_rev': 2},
      },
    );
    expect(t.widget<GlyphButton>(button).onPressed, isNotNull);
  });

  testWidgets('no draft plan: no approve-all glyph', (t) async {
    final db = fixtureDb();
    db.root = setAt(
      db.root,
      'tutor/v1-e2e/subjects/garden/meta/status',
      'active',
    );
    final stream = FakeStream();
    final s = await fixtureServices(db, stream);
    await pumpScreen(t, HomeScreen(services: s, onSignedOut: () {}));
    expect(bySpoken('Approve all', prefix: true), findsNothing);
  });
}
