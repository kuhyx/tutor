// Home's subject list: finished subjects (completed, review only) go last
// and stay hidden behind one glyph until it is pressed; each part runs from
// the fewest cards left for a tutor session to the most; on the desktop the
// list pages to fit the window, with the new-subject field always in view.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/home/home_snapshot.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/model/subject.dart';
import 'package:tutor/progress/session_work.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/ui/fit_pages.dart';
import 'package:tutor/ui/home_screen.dart';
import 'package:tutor/ui/home_subjects.dart';
import 'package:tutor/ui/subject_tile.dart';

import '../support/fake_rtdb.dart';
import '../support/fake_stream.dart';
import '../support/label_finders.dart';
import '../support/ui.dart';

const _car = 'How a car works';
const _garden = 'Vegetable gardening';
const _phone = Size(412, 900);

/// Adds subject [id] titled [title] with [status] to the fixture.
void _add(FakeRtdb db, String id, String title, {String status = 'active'}) {
  db.root = setAt(db.root, 'tutor/v1-e2e/subjects/$id/meta', {
    'title': title,
    'goal': title,
    'status': status,
    'created': 1,
    'rev': 1,
    'origin': 'generated',
  });
}

void _status(FakeRtdb db, String id, String status) =>
    db.root = setAt(db.root, 'tutor/v1-e2e/subjects/$id/meta/status', status);

/// Home with `car` completed and `apple` kept for review only (finished),
/// `zebra` active; `car` has one card due.
Future<void> _finished(WidgetTester t, {Size size = const Size(1366, 900)}) {
  final db = fixtureDb();
  _status(db, 'car', 'completed');
  _add(db, 'apple', 'Apple pie', status: 'review_only');
  _add(db, 'zebra', 'Zebra care');
  return _pump(t, db, size: size, due: true);
}

Future<void> _pump(
  WidgetTester t,
  FakeRtdb db, {
  Size size = const Size(1366, 900),
  bool due = false,
}) async {
  final s = await fixtureServices(db, FakeStream());
  if (due) {
    final month = fixtureNow - 30 * 86400000;
    await s.events.record(
      TaughtEvent(subject: 'car', card: 'eng-crank', at: month),
    );
  }
  await pumpScreen(
    t,
    HomeScreen(services: s, onSignedOut: () {}),
    size: size,
  );
}

double _y(WidgetTester t, Finder f) => t.getTopLeft(f).dy;

SubjectEntry _entry(String id, SubjectStatus status) => SubjectEntry(
  id,
  SubjectMeta(
    title: id,
    goal: '',
    status: status,
    created: 1,
    planRev: 0,
    rev: 1,
    origin: 'generated',
  ),
);

void main() {
  test('each part runs from the fewest cards left; no work: by title', () {
    final all = [
      _entry('a', SubjectStatus.active),
      _entry('b', SubjectStatus.active),
      _entry('c', SubjectStatus.active),
      _entry('d', SubjectStatus.drafting),
      _entry('e', SubjectStatus.completed),
      _entry('f', SubjectStatus.completed),
    ];
    final list = SubjectList.of(
      all,
      showDone: true,
      work: const {
        'a': SessionWork(done: 0, total: 300, estimated: true),
        'b': SessionWork(done: 113, total: 121),
        'c': SessionWork(done: 2, total: 24),
        'e': SessionWork(done: 1, total: 5),
        'f': SessionWork(done: 4, total: 5),
      },
    );
    expect(list.open.map((s) => s.id), ['b', 'c', 'a', 'd']);
    expect(list.done.map((s) => s.id), ['f', 'e']);
  });

  testWidgets('desktop: by cards left, each tile showing done/total', (
    t,
  ) async {
    final db = fixtureDb();
    // First by title, but 12 cards to go: after the car, before the garden.
    _add(db, 'aard', 'Aardvarks');
    db.root = setAt(db.root, 'tutor/v1-e2e/subjects/aard/plan', {
      'rev': 1,
      'status': 'approved',
      'modules': [
        {'id': 'm', 'title': 'M'},
      ],
    });
    _add(db, 'zebra', 'Zebra care'); // no plan: last
    await _pump(t, db);
    final order = [
      _y(t, find.text(_car)),
      _y(t, find.text('Aardvarks')),
      _y(t, find.text(_garden)),
      _y(t, find.text('Zebra care')),
    ];
    expect(order, [...order]..sort());
    expect(bySpoken('0 of about 12 cards done in a session'), findsOneWidget);
    expect(bySpoken('0 of about 48 cards done in a session'), findsOneWidget);
    expect(find.text('0/~48'), findsOneWidget);
    expect(find.byType(SubjectWorkStat), findsNWidgets(3));
  });

  testWidgets('phone: a tile shows done/total too', (t) async {
    await _pump(t, fixtureDb(), size: _phone);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('subject-tile-garden')),
        matching: find.text('0/~48'),
      ),
      findsOneWidget,
    );
  });

  test('finished subjects go last, each part by title without work', () {
    final all = [
      _entry('a', SubjectStatus.completed),
      _entry('b', SubjectStatus.active),
      _entry('c', SubjectStatus.reviewOnly),
      _entry('d', SubjectStatus.draft),
      _entry('e', SubjectStatus.failed),
      _entry('f', SubjectStatus.drafting),
    ];
    final hidden = SubjectList.of(all, showDone: false);
    expect(hidden.open.map((s) => s.id), ['b', 'd', 'e', 'f']);
    expect(hidden.done.map((s) => s.id), ['a', 'c']);
    expect(hidden.listed.map((s) => s.id), ['b', 'd', 'e', 'f']);
    final shown = SubjectList.of(all, showDone: true);
    expect(shown.listed.map((s) => s.id), ['b', 'd', 'e', 'f', 'a', 'c']);
    expect(completedLabel(2, shown: false), 'Show completed (2)');
    expect(completedLabel(2, shown: true), 'Hide completed (2)');
  });

  testWidgets('desktop: finished subjects are hidden until the glyph', (
    t,
  ) async {
    await _finished(t);
    expect(find.text(_car), findsNothing);
    expect(find.text('Apple pie'), findsNothing);
    expect(find.text(_garden), findsOneWidget);
    expect(find.text('Zebra care'), findsOneWidget);
    // Their due cards still count on the Review button.
    expect(glyphsLabelled('Review (1 due)'), findsOneWidget);

    await t.tap(glyphsLabelled('Show completed (2)'));
    await t.pumpAndSettle();
    final toggle = glyphsLabelled('Hide completed (2)');
    expect(toggle, findsOneWidget);
    // Open ones first, then the glyph, then the finished ones.
    final order = [
      _y(t, find.text(_garden)),
      _y(t, find.text('Zebra care')),
      _y(t, toggle),
      // Car has cards to count; Apple pie, no plan yet, goes after it.
      _y(t, find.text(_car)),
      _y(t, find.text('Apple pie')),
    ];
    expect(order, [...order]..sort());
    // The car's tile now carries its own due glyph too.
    expect(glyphsLabelled('Review (1 due)'), findsNWidgets(2));
    // The current subject (car) is marked as such once shown.
    expect(bySpoken('New material from here'), findsOneWidget);

    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(find.text(_car), findsNothing);
    expect(glyphsLabelled('Show completed (2)'), findsOneWidget);
  });

  testWidgets('a completed current subject: hidden, the session button '
      'still continues it', (t) async {
    await _finished(t);
    expect(bySpoken('New material from here'), findsNothing);
    expect(glyphsLabelled('Continue session'), findsOneWidget);
  });

  testWidgets('no finished subject: no glyph', (t) async {
    await _pump(t, fixtureDb());
    expect(find.byKey(const ValueKey('completed-toggle')), findsNothing);
    expect(find.text(_car), findsOneWidget);
  });

  testWidgets('phone: the grid hides finished tiles behind one tile', (
    t,
  ) async {
    await _finished(t, size: _phone);
    Finder tile(String id) => find.byKey(ValueKey('subject-tile-$id'));
    expect(tile('car'), findsNothing);
    expect(tile('apple'), findsNothing);
    expect(tile('garden'), findsOneWidget);
    expect(tile('zebra'), findsOneWidget);

    await t.tap(controlByLabel('Show completed (2)'));
    await t.pumpAndSettle();
    // Reading order (rows, then columns): open, the glyph, finished, "+".
    Offset at(Finder f) => t.getCenter(f);
    int before(Offset a, Offset b) =>
        a.dy == b.dy ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy);
    final cells = [
      at(tile('garden')),
      at(tile('zebra')),
      at(find.byKey(const ValueKey('completed-tile'))),
      at(tile('car')),
      at(tile('apple')),
      at(controlByLabel('New subject')),
    ];
    expect(cells, [...cells]..sort(before));

    await t.tap(controlByLabel('Hide completed (2)'));
    await t.pumpAndSettle();
    expect(tile('car'), findsNothing);
  });

  testWidgets('1366x768: many subjects page to fit, the field in view', (
    t,
  ) async {
    const window = Size(1366, 768);
    final db = fixtureDb();
    final titles = {_car, _garden};
    for (var i = 1; i <= 14; i++) {
      final title = 'Subject ${i.toString().padLeft(2, '0')}';
      _add(db, 's$i', title);
      titles.add(title);
    }
    await _pump(t, db, size: window);

    // Nothing scrolls but a text field's own box.
    for (final s in t.stateList<ScrollableState>(find.byType(Scrollable))) {
      if (s.position.axis != Axis.vertical) continue;
      final inField = find
          .ancestor(
            of: find.byWidget(s.widget),
            matching: find.byType(EditableText),
          )
          .evaluate()
          .isNotEmpty;
      if (!inField) expect(s.position.maxScrollExtent, lessThanOrEqualTo(0));
    }

    final next = find.byKey(const ValueKey('fit-next'));
    expect(next.hitTestable(), findsOneWidget);
    expect(find.text('1/1'), findsNothing);
    final seen = <String>{};
    var pages = 0;
    while (true) {
      pages++;
      final bar = t.getRect(find.byType(FitPagerBar));
      expect(bar.bottom, lessThanOrEqualTo(window.height));
      // The new-subject field: on every page, whole and tappable.
      final field = find.byType(TextField);
      expect(field.hitTestable(), findsOneWidget, reason: 'page $pages');
      expect(t.getRect(field).bottom, lessThanOrEqualTo(window.height));
      for (final tile in find.byType(SubjectTile).hitTestable().evaluate()) {
        final r = t.getRect(find.byWidget(tile.widget));
        expect(r.bottom, lessThanOrEqualTo(bar.top + 0.5), reason: 'cut');
        seen.add((tile.widget as SubjectTile).entry.meta.title);
      }
      final button = t.widget<IconButton>(next);
      if (button.onPressed == null) break;
      await t.tap(next);
      await t.pumpAndSettle();
    }
    expect(pages, greaterThan(1));
    expect(find.text('$pages/$pages'), findsOneWidget);
    expect(seen, titles);

    await t.tap(find.byKey(const ValueKey('fit-prev')));
    await t.pumpAndSettle();
    expect(find.text('${pages - 1}/$pages'), findsOneWidget);
  });

  testWidgets('the paged list ends with the glyph; it shows the rest', (
    t,
  ) async {
    final db = fixtureDb();
    _status(db, 'car', 'completed');
    for (var i = 1; i <= 14; i++) {
      _add(db, 's$i', 'Subject ${i.toString().padLeft(2, '0')}');
    }
    await _pump(t, db, size: const Size(1366, 768));
    final toggle = find.byKey(const ValueKey('completed-toggle'));
    expect(toggle.hitTestable(), findsNothing);
    final next = find.byKey(const ValueKey('fit-next'));
    while (t.widget<IconButton>(next).onPressed != null) {
      await t.tap(next);
      await t.pumpAndSettle();
    }
    expect(toggle.hitTestable(), findsOneWidget);
    expect(find.text(_car), findsNothing);
    await t.tap(toggle);
    await t.pumpAndSettle();
    // The car follows the glyph, on this page or the next.
    if (find.text(_car).hitTestable().evaluate().isEmpty) {
      await t.tap(next);
      await t.pumpAndSettle();
    }
    expect(find.text(_car).hitTestable(), findsOneWidget);
  });
}
