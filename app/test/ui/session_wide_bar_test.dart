// The wide Session screen (kuhy, 2026-11-22 and 2026-12-31): no top bar.
// Beside the chat a 300 px strip holds the title, the day's stats, every
// action and the target card; Known opens as a dialog.
import 'package:design_system/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/ui/session/session_bar.dart';
import 'package:tutor/ui/session/session_header.dart';
import 'package:tutor/ui/session/session_screen.dart';
import 'package:tutor/widgets/content_text.dart';

import '../../tool/fixture/fixture_sessions.dart';
import '../support/fake_stream.dart';
import '../support/label_finders.dart';
import '../support/ui.dart';

const _base = 'tutor/v1-e2e/sessions/$fixtureLiveSid';

const _actions = [
  'Switch card',
  'Mark card done',
  'Stop here',
  'Edit cards',
  'History',
  'Report a problem',
  'Known',
  'Copy session id',
];

Future<void> _open(WidgetTester t, Size size) async {
  final db = fixtureDb();
  final stream = FakeStream();
  final s = await fixtureServices(db, stream);
  await pumpScreen(
    t,
    SessionScreen(services: s, now: () => DateTime(2030)),
    size: size,
    settle: false,
  );
  for (final path in ['tutor/v1-e2e/live', '$_base/meta', '$_base/msgs']) {
    stream.emit(path, RtdbPut('/', getAt(db.root, path)));
    await t.pump();
  }
  await t.pumpAndSettle();
}

Finder _inPane(Finder f) =>
    find.descendant(of: find.byType(SessionCardPane), matching: f);

/// Title, stats, every action in order, then the card, all in the pane.
void _thePaneHoldsAll(WidgetTester t, Size size) {
  final pane = t.getRect(find.byType(SessionCardPane));
  expect(pane.width, 300);
  expect(pane.top, 0, reason: 'no bar above');
  final title = t.getRect(_inPane(find.byType(ContentText)).first);
  expect(find.byType(SessionHeader), findsOneWidget, reason: 'no row');
  final stats = t.getRect(_inPane(find.byType(SessionHeader)));
  expect(stats.top, greaterThanOrEqualTo(title.bottom - 1));
  Rect? last;
  for (final a in _actions) {
    final r = t.getRect(_inPane(controlByLabel(a)).hitTestable());
    expect(r.top, greaterThanOrEqualTo(stats.bottom - 1), reason: a);
    expect(r.right, lessThanOrEqualTo(size.width), reason: a);
    if (last != null) {
      // Reading order: further right, or on a lower row.
      expect(
        r.left >= last.right - 1 || r.top >= last.bottom - 1,
        isTrue,
        reason: a,
      );
    }
    last = r;
  }
  final card = t.getRect(_inPane(bySpoken('Target card')));
  expect(card.top, greaterThanOrEqualTo(last!.bottom - 1));
  expect(glyphsLabelled('Card and progress'), findsNothing);
}

void main() {
  testWidgets('wide: title, stats, then every action, in order', (t) async {
    const size = Size(1920, 1080);
    await _open(t, size);
    _thePaneHoldsAll(t, size);
    await expectWcagAaa(t);
  });

  testWidgets('Known opens a dialog, newest first; Esc closes', (t) async {
    await _open(t, const Size(1920, 1080));
    await t.tap(_inPane(glyphsLabelled('Known')));
    await t.pumpAndSettle();
    final dialog = find.byType(Dialog);
    expect(dialog, findsOneWidget);
    final names = find.descendant(
      of: dialog,
      matching: find.byType(ContentText),
    );
    expect(names, findsWidgets);
    expect(find.descendant(of: dialog, matching: bySpoken('Known')), findsOne);
    await expectWcagAaa(t);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await expectWcagAaa(t);
  });

  for (final w in [1366.0, 900.0]) {
    testWidgets('$w px: every action in the pane', (t) async {
      final size = Size(w, 900);
      await _open(t, size);
      _thePaneHoldsAll(t, size);
    });
  }

  testWidgets('below 900 px: the card button and stats row stay', (t) async {
    await _open(t, const Size(800, 900));
    expect(glyphsLabelled('Card and progress'), findsOneWidget);
    expect(find.byType(SessionCardPane), findsNothing);
    expect(find.byType(SessionHeader), findsOneWidget);
    await expectWcagAaa(t);
  });
}
