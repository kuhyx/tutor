// A lesson's ``` block in the chat bubble: code font on its own background,
// indents kept, no marks and no language name; part of the chat's one
// selection.
import 'package:design_system/design_system.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/message.dart';
import 'package:tutor/ui/session/bubble_code.dart';
import 'package:tutor/ui/session/message_tile.dart';
import 'package:tutor/ui/sql/data_grid.dart';
import 'package:tutor/widgets/text_free_theme.dart';

import '../support/no_words.dart';

const _code =
    'function visit(n: Node | null): number {\n'
    '  if (!n) return 0;\n'
    '  return 1 + visit(n.left) + visit(n.right);\n'
    '}';

Future<void> _pump(WidgetTester t, String role, {bool drafting = false}) =>
    t.pumpWidget(
      MaterialApp(
        theme: textFreeTheme(buildLightTheme()),
        home: Scaffold(
          body: SingleChildScrollView(
            child: MessageTile(
              message: Message(
                role: role,
                text:
                    'Trace `visit` by hand:\n\n```ts\n$_code\n'
                    '${drafting ? '' : '```\n\nWhat does it return?'}',
              ),
              drafting: drafting,
            ),
          ),
        ),
      ),
    );

Finder _rich(String s) => find.textContaining(s, findRichText: true);

void main() {
  for (final role in ['tutor', 'learner']) {
    testWidgets('a ```ts block in a $role bubble is drawn as code', (t) async {
      await _pump(t, role);
      // The whole block in one text: every indent and line break is there.
      final text = t.widget<Text>(find.text(_code));
      expect(text.style!.fontFamily, kMonoFamily);
      expect(_rich('`'), findsNothing);
      expect(_rich('ts\n'), findsNothing);
      expect(_rich('What does it return?'), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);

      // Its background shows on the bubble's fill.
      final box = t.widget<DecoratedBox>(
        find
            .ancestor(of: find.text(_code), matching: find.byType(DecoratedBox))
            .first,
      );
      final tint = (box.decoration as BoxDecoration).color!;
      final fill = t
          .widget<Material>(
            find
                .descendant(
                  of: find.byType(AppBubble),
                  matching: find.byType(Material),
                )
                .first,
          )
          .color!;
      expect(Color.alphaBlend(tint, fill), isNot(fill));
      await expectNoWords(t, 'a code block');
    });
  }

  testWidgets('a block still being written is code already', (t) async {
    await _pump(t, 'tutor', drafting: true);
    expect(find.text(_code), findsOneWidget);
    expect(_rich('`'), findsNothing);
  });

  testWidgets('on a phone a long line goes on under its own indent', (t) async {
    t.view
      ..physicalSize = const Size(360, 1600)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await _pump(t, 'tutor');
    final text = find.descendant(
      of: find.byType(BubbleCode),
      matching: find.byType(RichText),
    );
    final p = t.renderObject<RenderParagraph>(text);
    final lines = p.text.toPlainText().split('\n');
    final from = lines.indexWhere((l) => l.startsWith('  return 1'));
    expect(lines.length, greaterThan(_code.split('\n').length));
    expect(lines.last, '}');
    for (final l in lines.sublist(from + 1, lines.length - 1)) {
      expect(l, startsWith('     '), reason: 'three deeper than the return');
    }
    // No line wraps once more by itself.
    final one = p.getFullHeightForCaret(const TextPosition(offset: 0));
    expect(p.size.height, closeTo(one * lines.length, 1));
  });

  test('hangCode breaks at a space, else at the edge; short code stays', () {
    expect(hangCode('a b\n\n  c', 10), 'a b\n\n  c');
    expect(
      hangCode('  return aaaa + bbbb;', 12),
      '  return\n     aaaa +\n     bbbb;',
    );
    expect(hangCode('abcdefghij', 6), 'abcdef\n   ghi\n   j');
    expect(hangCode('\tx', 10), '    x');
    expect(hangCode('${' ' * 9}abcd', 6), '${' ' * 9}a\n   bcd');
    expect(hangCode('abc   ', 4), 'abc');
    expect(hangCode('abcd', 0), 'abcd');
  });
}
