import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/home/catalog.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/ui/home_screen.dart';
import 'package:tutor/ui/nav.dart';
import 'package:tutor/ui/stats_charts.dart';
import 'package:tutor/ui/stats_screen.dart';

import '../support/fake_stream.dart';
import '../support/label_finders.dart';
import '../support/learn_finders.dart';
import '../support/ui.dart';

/// The bar chart whose spoken label contains [part].
Finder _bars(String part) => find.byWidgetPredicate(
  (w) => w is StatBars && w.semanticLabel.contains(part),
);

const _day = 86400000;
final _now = DateTime.fromMillisecondsSinceEpoch(fixtureNow);

/// car's engine cards: taught 40, 20 and 3 days ago and reviewed since;
/// one review today (Again) and one yesterday.
Future<void> _seed(TutorServices s) async {
  final n = fixtureNow;
  Future<void> rec(LogEvent e) async {
    await s.events.record(e);
  }

  for (final (card, ago) in [
    ('eng-strokes', 40),
    ('eng-crank', 20),
    ('eng-valves', 3),
  ]) {
    await rec(TaughtEvent(subject: 'car', card: card, at: n - ago * _day));
  }
  await rec(
    ReviewEvent(
      subject: 'car',
      card: 'eng-strokes',
      at: n - 37 * _day,
      grade: Grade.good,
      rev: 1,
    ),
  );
  await rec(
    ReviewEvent(
      subject: 'car',
      card: 'eng-crank',
      at: n - _day,
      grade: Grade.good,
      rev: 1,
      durMs: 60000,
    ),
  );
  await rec(
    ReviewEvent(
      subject: 'car',
      card: 'eng-strokes',
      at: n - 3600000,
      grade: Grade.again,
      rev: 1,
      durMs: 120000,
    ),
  );
}

Future<TutorServices> _services({bool seed = true}) async {
  final s = await fixtureServices(fixtureDb(), FakeStream());
  if (seed) await _seed(s);
  return s;
}

Future<void> _pump(WidgetTester t, TutorServices s) => pumpScreen(
  t,
  StatsScreen(services: s, now: () => _now),
  size: const Size(1366, 9000),
);

void main() {
  testWidgets('every section, from the log', (t) async {
    await _pump(t, await _services());
    expect(spoken('Statistics'), findsOneWidget);
    expect(spoken('Studied: 1'), findsOneWidget);
    expect(spoken('Again: 1'), findsOneWidget);
    expect(spoken('Correct: 0%'), findsOneWidget);
    expect(spoken('Minutes: 2'), findsNWidgets(1));
    expect(spoken('Current streak in days: 2'), findsOneWidget);
    expect(spoken('Longest streak in days: 2'), findsOneWidget);
    expect(find.byType(StatHeatmap), findsOneWidget);
    expect(_bars('Future due: 1 today, 0 tomorrow, 2 in'), findsOneWidget);
    expect(_bars('Reviews per day, 4 in 30 days'), findsOneWidget);
    expect(spoken('Cards: 4'), findsOneWidget);
    expect(spoken('New: 1'), findsOneWidget);
    expect(spoken('Learning: 1'), findsOneWidget);
    expect(spoken('Young: 1'), findsOneWidget);
    expect(spoken('Mature: 1'), findsOneWidget);
    expect(spoken('Young Again: 1'), findsOneWidget);
    expect(spoken('Young Good: 1'), findsOneWidget);
    expect(spoken('True retention'), findsOneWidget);
    expect(spoken('today young 0%, 0 of 1'), findsOneWidget);
    expect(spoken('yesterday young 100%, 1 of 1'), findsOneWidget);
    expect(spokenHas('Card difficulty, 3 cards'), findsOneWidget);
    expect(_bars('Card intervals in days: <1 0, 1 0, 2 2,'), findsOneWidget);
    expect(_bars('90% 2'), findsOneWidget);
    expect(spokenHas('Card stability in days, 3 cards'), findsOneWidget);
    expect(spokenHas('Card retrievability now, 3 cards'), findsOneWidget);
    expect(spokenHas('Nothing studied yet'), findsNothing);
    await expectWcagAaa(t);
  });

  testWidgets('period, rating mode and subject filters', (t) async {
    await _pump(t, await _services());
    expect(chipSelected(t, '1 month'), isTrue);
    await t.tap(chipSpoken('All time'));
    await t.pumpAndSettle();
    expect(chipSelected(t, 'All time'), isTrue);
    expect(_bars('Reviews per day, 6 in 41 days'), findsOneWidget);
    await t.tap(chipSpoken('1 year'));
    await t.pumpAndSettle();
    expect(_bars('in 365 days'), findsOneWidget);
    await t.tap(chipSpoken('By rating'));
    await t.pumpAndSettle();
    expect(chipSelected(t, 'By rating'), isTrue);
    expect(_bars('by rating'), findsOneWidget);
    await t.tap(chipSpoken('By card age'));
    await t.pumpAndSettle();
    expect(_bars('by card age'), findsOneWidget);
    // One subject: garden has no card and no entry.
    await t.tap(find.byType(AppMenuField<String>));
    await t.pumpAndSettle();
    await t.tap(find.text('Vegetable gardening').last);
    await t.pumpAndSettle();
    expect(spoken('Cards: 0'), findsOneWidget);
    expect(spokenHas('Nothing studied yet'), findsOneWidget);
    await t.tap(find.byType(AppMenuField<String>));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.layers_outlined).last);
    await t.pumpAndSettle();
    expect(spoken('Cards: 4'), findsOneWidget);
  });

  testWidgets('no log yet; a broken cache shows the error cue', (t) async {
    final s = await _services(seed: false);
    await _pump(t, s);
    expect(spokenHas('Nothing studied yet'), findsOneWidget);
    expect(spoken('Current streak in days: 0'), findsOneWidget);
    expect(spoken('Correct: -'), findsOneWidget);
    await s.kv.set(kCatalogCacheKey, 'not json');
    await pumpScreen(t, StatsScreen(services: s, key: UniqueKey()));
    expect(cueHas('Could not load'), findsOneWidget);
    await expectWcagAaa(t);
  });

  testWidgets('phone width pages the sections', (t) async {
    await pumpScreen(
      t,
      StatsScreen(services: await _services(), now: () => _now),
      size: const Size(412, 900),
    );
    expect(spoken('Statistics'), findsOneWidget);
    // overflow check: reported by the framework itself
    await expectWcagAaa(t);
  });

  testWidgets('Home menu and /stats open it', (t) async {
    final s = await _services();
    await pumpScreen(t, HomeScreen(services: s, onSignedOut: () {}));
    await t.tap(find.byIcon(Icons.more_vert));
    await t.pumpAndSettle();
    await t.tap(bySpoken('Statistics').first);
    await t.pumpAndSettle();
    expect(find.byType(StatsScreen), findsOneWidget);
    await systemBack(t);
    await t.pumpAndSettle();
    unawaited(openRoute(t.element(find.byType(HomeScreen)), s, '/stats'));
    await t.pumpAndSettle();
    expect(find.byType(StatsScreen), findsOneWidget);
  });
}
