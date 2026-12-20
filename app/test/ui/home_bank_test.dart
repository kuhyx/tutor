import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/ui/home_screen.dart';

import '../support/fake_stream.dart';
import '../support/label_finders.dart';
import '../support/ui.dart';

/// Home with `stats.today` patched by [today] (the carry-over bank fields).
Future<void> _home(WidgetTester t, Map<String, Object> today) async {
  final db = fixtureDb();
  for (final MapEntry(:key, :value) in today.entries) {
    db.root = setAt(db.root, 'tutor/v1-e2e/stats/today/$key', value);
  }
  final s = await fixtureServices(db, FakeStream());
  await pumpScreen(
    t,
    HomeScreen(services: s, onSignedOut: () {}),
    size: const Size(412, 1400),
  );
}

void main() {
  testWidgets('Home shows the bank beside the credited counter', (t) async {
    await _home(t, {'banked': 25, 'prepaid': 15});
    expect(bySpoken('Credited 23/60 min'), findsOneWidget);
    expect(bySpoken('Banked 25 min · prepaid 15'), findsOneWidget);
    expect(find.text('25 · 15'), findsOneWidget); // glyph + numbers
  });

  testWidgets('only prepaid is enough to show it', (t) async {
    await _home(t, {'banked': 0, 'prepaid': 30});
    expect(bySpoken('Banked 0 min · prepaid 30'), findsOneWidget);
  });

  testWidgets('an empty bank, or an older worker, shows nothing', (t) async {
    await _home(t, {'banked': 0, 'prepaid': 0});
    expect(bySpoken('Banked', prefix: true), findsNothing);
    await _home(t, {});
    expect(bySpoken('Banked', prefix: true), findsNothing);
  });

  testWidgets('own and LeetCode minutes ride beside the bank', (t) async {
    await _home(t, {
      'banked': 26,
      'prepaid': 15,
      'own_minutes': 2,
      'lc_minutes': 1,
    });
    expect(bySpoken('Banked 26 min · prepaid 15'), findsOneWidget);
    expect(bySpoken('2 min own work today'), findsOneWidget);
    expect(bySpoken('1 min LeetCode today'), findsOneWidget);
  });
}
