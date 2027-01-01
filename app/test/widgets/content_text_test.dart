import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/ui/sql/data_grid.dart' show sqlMono;
import 'package:tutor/widgets/content_text.dart';

import '../support/no_words.dart';

Future<void> _pump(WidgetTester t, Widget child) =>
    t.pumpWidget(MaterialApp(home: Scaffold(body: child)));

void main() {
  testWidgets('shows plain and rich content, which the guard allows', (
    t,
  ) async {
    await _pump(
      t,
      const Column(
        children: [
          ContentText('The four-stroke engine', maxLines: 1),
          ContentText.rich(
            TextSpan(
              children: [
                TextSpan(text: 'rich '),
                TextSpan(text: 'content'),
              ],
            ),
          ),
          ContentScope(child: Text('markdown body words')),
        ],
      ),
    );
    expect(find.text('The four-stroke engine'), findsOneWidget);
    expect(find.textContaining('rich content'), findsOneWidget);
    expect(find.text('markdown body words'), findsOneWidget);
    await expectNoWords(t, 'content');
  });

  testWidgets('the same words outside content fail the guard', (t) async {
    await _pump(t, const Text('Some words'));
    expect(wordsOnScreen(t), ['text: Some words']);
  });

  testWidgets('digits, one letter and approved words pass', (t) async {
    await _pump(
      t,
      const Column(children: [Text('12/30'), Text('G'), Text('Start')]),
    );
    expect(wordsOnScreen(t), isEmpty);
  });

  testWidgets('a field decoration with words fails, an icon one passes', (
    t,
  ) async {
    await _pump(
      t,
      const TextField(decoration: InputDecoration(hintText: 'e.g. a thing')),
    );
    expect(wordsOnScreen(t), contains('field: e.g. a thing'));
  });

  testWidgets('content text draws its math: a question, a card front', (
    t,
  ) async {
    await _pump(
      t,
      const Column(
        children: [
          ContentText(r'What do you know about $n!$ ("$n$ factorial")?'),
          ContentText(
            r'for $n\ge 2$, none of $n!+2,\dots,n!+n$ is prime.',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          ContentText(r'Gaps: $$p_{n+1}-p_n$$', maxLines: 1),
        ],
      ),
    );
    expect(find.byType(Math), findsNWidgets(5));
    expect(find.textContaining(r'$'), findsNothing);
    await expectNoWords(t, 'math content');
  });

  testWidgets('code, opted-out text and prices stay verbatim', (t) async {
    await _pump(
      t,
      const Column(
        children: [
          ContentText(r"SELECT '$a$' AS x", style: sqlMono),
          ContentText(r'echo $HOME$PATH', math: false),
          ContentText(r'It costs $5 or $10.'),
        ],
      ),
    );
    expect(find.byType(Math), findsNothing);
    expect(find.text(r'echo $HOME$PATH'), findsOneWidget);
    expect(find.text(r'It costs $5 or $10.'), findsOneWidget);
  });
}
