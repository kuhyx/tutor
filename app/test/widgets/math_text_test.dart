import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/util/math_parts.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/math_text.dart';

import '../support/no_words.dart';

Future<void> _pump(WidgetTester t, Widget child) =>
    t.pumpWidget(MaterialApp(home: Scaffold(body: child)));

void main() {
  test('splits words, inline and display math', () {
    expect(mathParts(r'Prove that $p \mid ab$ implies:$$p \mid a$$done'), [
      const MathPart('Prove that '),
      const MathPart(r'p \mid ab', tex: true),
      const MathPart(' implies:'),
      const MathPart(r'p \mid a', tex: true, display: true),
      const MathPart('done'),
    ]);
  });

  test('a part equals its twin and prints as its source', () {
    const inline = MathPart('x', tex: true);
    expect(inline.hashCode, const MathPart('x', tex: true).hashCode);
    expect(inline, isNot(const MathPart('x')));
    expect(inline.toString(), r'$x$');
    expect(const MathPart('x', tex: true, display: true).toString(), r'$$x$$');
    expect(const MathPart('x').toString(), 'x');
  });

  test('prices, spaced dollars and escapes stay words', () {
    for (final s in [
      r'It costs $5 or $10.',
      r'a $ b $ c',
      r'\$x\$ is literal',
      r'no close $x',
      r'empty $$$$',
    ]) {
      expect(mathParts(s).where((p) => p.tex), isEmpty, reason: s);
    }
    expect(mathParts(r'\$5'), [const MathPart(r'$5')]);
    expect(mathParts(r'$a\$b$'), [const MathPart(r'a\$b', tex: true)]);
  });

  test('math counts as wide as it draws', () {
    expect(shownTex(r'\frac{a}{b}'), 'ab');
    expect(shownTex(r'\cos\theta'), 'xx');
    expect(shownTex(r'\left( x \right)'), '(x)');
    expect(shownTex(r'\operatorname{sim}(a, b)'), 'sim(a,b)');
    expect(shownTex(r'a \, b'), 'ab');
    expect(shownTex(r'\{x\}'), 'xxx');
    expect(shownTex('x^{2}_{i}'), 'x2i');
    expect(shownTex(r'\,'), 'x');
  });

  testWidgets('plain text is a ContentText as before', (t) async {
    await _pump(t, const MathText('Why are there infinitely many primes?'));
    expect(find.text('Why are there infinitely many primes?'), findsOneWidget);
    expect(find.byType(Math), findsNothing);
  });

  testWidgets('math is drawn as TeX inside content', (t) async {
    await _pump(
      t,
      const MathText(r'Prove that $n! + 1$ has a prime factor $p > n$.'),
    );
    expect(find.byType(Math), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(ContentText),
        matching: find.byType(Math),
      ),
      findsNWidgets(2),
    );
    await expectNoWords(t, 'math');
  });

  testWidgets('a display line and bad TeX show, never blank', (t) async {
    await _pump(
      t,
      const SizedBox(
        width: 300,
        child: MathText(r'Euclid: $$\prod_{i=1}^{k} p_i + 1$$ and $\frac{1$.'),
      ),
    );
    expect(t.takeException(), isNull);
    expect(find.byType(Math), findsNWidgets(2));
    expect(find.textContaining(r'$\frac{1$'), findsOneWidget);
  });
}
