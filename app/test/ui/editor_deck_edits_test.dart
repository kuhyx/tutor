// Undo of the tutor's structure edits in the Editor (deck-edits §3): a live
// card the tutor moved or re-required shows "Moved by tutor" with Restore
// (`card_restore` reverts the move or the requires change); a card a
// `prereq` edit added (`prereq_for`) offers Remove, which takes every card of
// that edit (`card_remove`).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/ui/editor_screen.dart';

import '../support/fake_rtdb.dart';
import '../support/fake_stream.dart';
import '../support/learn_finders.dart';
import '../support/ui.dart';

Map<String, Object?> _card(
  int order,
  String front,
  Map<String, Object?> tutor,
) => {
  'module': 'engine',
  'order': order,
  'front': front,
  'back': 'An answer.',
  'source': 'https://en.wikipedia.org/wiki/Piston',
  'excerpt': 'a piston is a moving part that slides in a cylinder',
  'rev': 1,
  'origin': 'edited',
  'suspended': false,
  'tutor': tutor,
};

Future<(FakeStream, FakeRtdb)> _open(
  WidgetTester t,
  String id,
  Map<String, Object?> card,
) async {
  final db = fixtureDb();
  db.root = setAt(db.root, 'tutor/v1-e2e/subjects/car/cards/$id', card);
  final stream = FakeStream();
  final s = await fixtureServices(db, stream);
  await pumpScreen(
    t,
    EditorScreen(services: s, subject: 'car'),
    size: const Size(800, 1600),
  );
  await t.tap(find.text('The four-stroke engine'));
  await t.pumpAndSettle();
  return (stream, db);
}

void main() {
  testWidgets('Restore reverts a tutor move', (t) async {
    final (stream, db) = await _open(
      t,
      'eng-moved',
      _card(2, 'Where does the piston move?', {
        'moved': {'at': 1, 'module': 'engine', 'order': 5, 'shifted': 2},
      }),
    );
    expect(iconSpoken('Moved by tutor'), findsOneWidget);
    expect(
      hinted("Undoes the tutor's move or prerequisite change"),
      findsOneWidget,
    );
    await t.tap(spoken('Restore'));
    await sent(t);
    final restore = await answer(t, db, stream, data: {'card': 'eng-moved'});
    expect(restore['kind'], 'card_restore');
    expect(restore['body'], {'subject': 'car', 'card': 'eng-moved'});
  });

  testWidgets('Remove of a prerequisite says it takes the whole edit', (
    t,
  ) async {
    final (stream, db) = await _open(
      t,
      'eng-basic',
      _card(1, 'What is a cylinder?', {'added': 3, 'prereq_for': 'eng-crank'}),
    );
    expect(
      hinted('Removes every prerequisite this edit added'),
      findsOneWidget,
    );
    await t.tap(spoken('Remove'));
    await sent(t);
    final remove = await answer(t, db, stream, data: {'card': 'eng-basic'});
    expect(remove['kind'], 'card_remove');
    expect(remove['body'], {'subject': 'car', 'card': 'eng-basic'});
  });
}
