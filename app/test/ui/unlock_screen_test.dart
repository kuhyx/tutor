import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/ui/unlock_screen.dart';

import '../support/fake_stream.dart';
import '../support/learn_finders.dart';
import '../support/no_words.dart';
import '../support/ui.dart';

// The fixture: Mon 10-12 met (quota 30, 10 from the bank), 20 banked for
// Tue (15) and Wed (5 of 15), then each day's quota in full.
void main() {
  testWidgets('each day: what the bank pays and what is left to do', (t) async {
    final s = await fixtureServices(fixtureDb(), FakeStream());
    await pumpScreen(
      t,
      UnlockScreen(services: s),
      size: const Size(1366, 1600),
    );
    expect(spoken('Unlock'), findsOneWidget);
    expect(
      spoken('10/12: quota 30, bank pays 10, 0 still to do, bank after 20'),
      findsOneWidget,
    );
    expect(
      spoken('10/13: quota 15, bank pays 15, 0 to do, bank after 5'),
      findsOneWidget,
    );
    expect(
      spoken('10/14: quota 15, bank pays 5, 10 to do, bank after 0'),
      findsOneWidget,
    );
    expect(spoken('2 days the bank pays in full'), findsOneWidget);
    expect(spoken('390 own minutes over 15 days'), findsOneWidget);
    expect(find.text('6:30'), findsOneWidget);
    await expectNoWords(t, 'unlock forecast');
  });

  testWidgets('a simulated day moves the days after it', (t) async {
    final s = await fixtureServices(fixtureDb(), FakeStream());
    await pumpScreen(
      t,
      UnlockScreen(services: s),
      size: const Size(1366, 1600),
    );
    expect(spoken('Clear the simulation'), findsNothing);
    await t.tap(spokenHas('10/14: quota'));
    await t.pumpAndSettle();
    expect(spoken('On 10/14'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await t.tap(spoken('$unlockSimStep minutes more'));
      await t.pump();
    }
    expect(spoken('Simulated +20 minutes'), findsOneWidget);
    expect(
      spoken(
        '10/14: quota 15, bank pays 5, 10 to do, bank after 20, '
        'simulated +20',
      ),
      findsOneWidget,
    );
    expect(
      spoken('10/15: quota 15, bank pays 15, 0 to do, bank after 5'),
      findsOneWidget,
    );
    await expectNoWords(t, 'unlock forecast simulated');
    await t.tap(spoken('Clear the simulation'));
    await t.pump();
    for (var i = 0; i < 3; i++) {
      await t.tap(spoken('$unlockSimStep minutes fewer'));
      await t.pump();
    }
    expect(spoken('Simulated -15 minutes'), findsOneWidget);
    expect(
      spoken(
        '10/14: quota 15, bank pays 5, 10 to do, bank after 0, '
        'simulated -15, gate stays shut',
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.lock), findsOneWidget);
  });

  testWidgets('the month: done/asked before today, to do after', (t) async {
    final s = await fixtureServices(fixtureDb(), FakeStream());
    await pumpScreen(
      t,
      UnlockScreen(services: s),
      size: const Size(1366, 2400),
    );
    expect(spoken('10/02: 9 of 30 minutes, missed'), findsOneWidget);
    expect(spoken('10/05: 49 of 30 minutes, met'), findsOneWidget);
    // Today: `credited_minutes` (23) when `days` has less for it.
    expect(spoken('10/12: 23 of 30 minutes, open'), findsOneWidget);
    expect(spoken('10/13: 0 to do'), findsOneWidget);
    expect(spoken('10/31: 50 to do'), findsOneWidget);
    expect(find.text('49/30'), findsOneWidget);
    // The list keeps two weeks: 10/31 is only in the month.
    expect(spokenHas('10/31: quota'), findsNothing);
    await t.tap(spoken('10/20: 15 to do'));
    await t.pump();
    expect(spoken('On 10/20'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await t.tap(spoken('$unlockSimStep minutes fewer'));
      await t.pump();
    }
    expect(
      spoken('10/20: 15 to do, simulated -10, gate stays shut'),
      findsOneWidget,
    );
    expect(find.text('5/15'), findsOneWidget);
    // A past day is not a simulation's day.
    await t.tap(spoken('10/05: 49 of 30 minutes, met'));
    await t.pump();
    expect(spoken('On 10/20'), findsOneWidget);
    await expectNoWords(t, 'unlock month');
  });

  testWidgets('no forecast from an older worker; a malformed one', (t) async {
    final db = fixtureDb();
    db.root = setAt(db.root, 'tutor/v1-e2e/stats/forecast', null);
    final s = await fixtureServices(db, FakeStream());
    await pumpScreen(t, UnlockScreen(services: s));
    expect(spokenHas('No forecast yet'), findsOneWidget);
    await expectNoWords(t, 'unlock no forecast');
    db.root = setAt(db.root, 'tutor/v1-e2e/stats/forecast', 'malformed');
    await pumpScreen(t, UnlockScreen(services: s, key: UniqueKey()));
    expect(cueHas('Could not load'), findsOneWidget);
  });

  testWidgets('a phone pages the days, no words', (t) async {
    final s = await fixtureServices(fixtureDb(), FakeStream());
    await pumpScreen(t, UnlockScreen(services: s), size: const Size(412, 900));
    expect(spoken('2 days the bank pays in full'), findsOneWidget);
    await expectNoWords(t, 'unlock forecast phone');
  });
}
