// `/edit/<subject>/<card>`, leetcode-guard's link to a flagged card: the
// route opens the Editor on that card's form; an unknown card stays on the
// list. A `kuhytutor://edit/...` link and a new window's offer route there.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/ui/card_form.dart';
import 'package:tutor/ui/deep_link.dart';
import 'package:tutor/ui/editor_screen.dart';
import 'package:tutor/ui/nav.dart';

import '../support/fake_stream.dart';
import '../support/ui.dart';

void main() {
  test('an edit link and offer name the route', () {
    expect(
      routeFromAppLink(Uri.parse('kuhytutor://edit/car/eng-crank')),
      '/edit/car/eng-crank',
    );
    expect(handedOffer('learn /edit/car/eng-crank'), isTrue);
    expect(handedOffer('learn /plan/car'), isTrue);
  });

  Future<void> route(WidgetTester t, String path) async {
    final s = await fixtureServices(fixtureDb(), FakeStream());
    late BuildContext ctx;
    await pumpScreen(
      t,
      Builder(
        builder: (context) {
          ctx = context;
          return const SizedBox();
        },
      ),
      size: const Size(800, 1600),
    );
    final opening = openRoute(ctx, s, path);
    expect(opening, isNotNull);
    await t.pumpAndSettle();
  }

  testWidgets('the route opens the card form', (t) async {
    await route(t, '/edit/car/eng-crank');
    expect(find.byType(CardForm), findsOneWidget);
    expect(find.text('What does the crankshaft do?'), findsWidgets);
  });

  testWidgets('an unknown card leaves the editor list', (t) async {
    await route(t, '/edit/car/no-such-card');
    expect(find.byType(EditorScreen), findsOneWidget);
    expect(find.byType(CardForm), findsNothing);
  });
}
