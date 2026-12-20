// "Module Anki": a done-but-not-reviewed module offers "Review this
// module" (Home, Plan); the run holds every taught card of the module and
// re-queues Again/Hard until Good/Easy.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/log/event_log.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/progress/card_progress.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/ui/home_screen.dart';
import 'package:tutor/ui/plan_screen.dart';
import 'package:tutor/ui/review_screen.dart';
import 'package:tutor/util/ulid.dart';

import '../support/fake_stream.dart';
import '../support/learn_finders.dart';
import '../support/ui.dart';

/// The PC worker's device id: it writes `taught` (curriculum §4).
const _pcDev = '7c1e9a52-3b4d-4f60-8a1b-2c3d4e5f6a70';

/// Teaches [cards] of the fixture's `car` just now (nothing is due), as the
/// worker does: its own log, which the app pulls. (A `taught` in the app's
/// own log would make the app's ratings look like drill picks, §6.)
Future<TutorServices> _taught(List<String> cards) async {
  final s = await fixtureServices(fixtureDb(), FakeStream());
  final pc = EventLog(
    client: s.client,
    kv: MemoryKv(),
    dev: _pcDev,
    ulid: UlidGenerator(),
  );
  for (final c in cards) {
    await pc.record(TaughtEvent(subject: 'car', card: c, at: fixtureNow));
  }
  await pc.flush();
  await s.events.pull();
  return s;
}

Future<void> _rate(WidgetTester t, String grade) async {
  await t.tap(spoken('Show answer (Space)'));
  await t.pumpAndSettle();
  await t.tap(spoken(grade));
  await t.pumpAndSettle();
}

/// Phone Home: a subject's actions sit in its long-press sheet.
Future<void> _sheetOf(WidgetTester t, String id) async {
  await t.longPress(find.byKey(ValueKey('subject-tile-$id')));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Home: Review <module> runs its cards; Again comes back', (
    t,
  ) async {
    // fuel has one card in the catalog; engine is "mastered" on the PC.
    final s = await _taught(['fuel-spark', 'eng-strokes']);
    await pumpScreen(
      t,
      HomeScreen(services: s, onSignedOut: () {}),
      size: const Size(412, 900),
    );
    await _sheetOf(t, 'car');
    expect(spoken('Review Fuel and ignition'), findsOneWidget);
    expect(spoken('Review The four-stroke engine'), findsNothing);
    await t.tap(spoken('Review Fuel and ignition'));
    await t.pumpAndSettle();
    // The phone shows no title: the module is in the spoken name.
    expect(screenSpoken('Review: Fuel and ignition, 1 left'), findsOneWidget);
    await _rate(t, '1 Again');
    expect(find.text('What ignites the mixture?'), findsOneWidget);
    expect(reviewLeft(1), findsOneWidget);
    await _rate(t, '2 Hard');
    expect(find.text('What ignites the mixture?'), findsOneWidget);
    await _rate(t, '3 Good');
    expect(spokenHas('All done'), findsOneWidget);
    expect(spokenHas('Reviewed 1 card'), findsOneWidget);
    final grades = (await s.events.all())
        .map((e) => e.event)
        .whereType<ReviewEvent>()
        .map((e) => e.grade);
    expect(grades, [Grade.again, Grade.hard, Grade.good]);
    // Back on Home (the system back: no back arrow on a phone Review) the
    // module is reviewed: no action any more.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await _sheetOf(t, 'car');
    expect(spoken('Review Fuel and ignition'), findsNothing);
  });

  testWidgets('Plan: Review this module on a done module only', (t) async {
    final s = await _taught(['fuel-spark']);
    await pumpScreen(t, PlanScreen(services: s, subject: 'car'));
    expect(spoken('Review this module'), findsOneWidget);
    await t.tap(spoken('Review this module'));
    await t.pumpAndSettle();
    expect(find.text('What ignites the mixture?'), findsOneWidget);
    expect(reviewLeft(1), findsOneWidget);
  });

  testWidgets('Plan: nothing taught, nothing to review', (t) async {
    final s = await _taught([]);
    await pumpScreen(t, PlanScreen(services: s, subject: 'car'));
    expect(spoken('Review this module'), findsNothing);
    await pumpScreen(
      t,
      ReviewScreen(
        services: s,
        module: const ModuleRef(subject: 'car', module: 'fuel', title: 'F'),
      ),
    );
    expect(spoken('Review: F'), findsOneWidget);
    expect(spokenHas('Nothing to review'), findsOneWidget);
  });
}
