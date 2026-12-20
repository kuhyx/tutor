// All tutor-side text selects and copies as one selection: the chat list
// (messages, the spoken Tutor tag, questions) sits in ONE SelectionArea and its
// markdown is plain Text.rich (a nested SelectableText would split the
// selection per block); the composer's question texts are selectable too,
// while its boxes and chips keep working.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/util/device.dart';

import '../support/composer.dart';

Finder _area(Finder of) =>
    find.ancestor(of: of, matching: find.byType(SelectionArea));

void main() {
  tearDown(() => debugPhone = false);

  testWidgets('chat text shares one SelectionArea; no SelectableText', (
    t,
  ) async {
    await openComposer(t, phone: false);
    final message = rich('Good. Now three quick ones');
    expect(_area(message), findsOneWidget);
    final tag = find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == 'Tutor',
    );
    expect(_area(tag.first), findsOneWidget);
    final area = t.widget(_area(message));
    // An older message's question, further up the chat: the same area.
    final question = find.text('What moves inside the cylinder?');
    // The chat's scroll, found once: the reply leaves the short chat
    // viewport (the panel is pinned below) while it scrolls.
    final chat = t.widget(
      find.ancestor(of: message, matching: find.byType(Scrollable)).first,
    );
    await t.dragUntilVisible(
      question,
      find.byWidget(chat),
      const Offset(0, 300),
    );
    expect(t.widget(_area(question)), same(area));
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets('composer questions selectable; boxes and chips still work', (
    t,
  ) async {
    await openComposer(t, phone: false);
    expect(_area(find.text('Which stroke makes the power?')), findsWidgets);
    final box = find.byType(TextField).first;
    await t.tap(box);
    await t.pump();
    final editable = find.descendant(
      of: box,
      matching: find.byType(EditableText),
    );
    expect(t.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
    await t.enterText(box, 'typed');
    expect(t.widget<TextField>(box).controller!.text, 'typed');
    await t.ensureVisible(find.text('The camshaft lobe'));
    await t.tap(find.text('The camshaft lobe'));
    await t.pump();
    final third = find.byType(TextField).at(2);
    expect(t.widget<TextField>(third).controller!.text, 'The camshaft lobe');
  });
}
