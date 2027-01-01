import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/ui/session/md_text.dart';

import '../support/no_words.dart';

void main() {
  testWidgets('a tutor reply draws its math in paragraphs and lists', (
    t,
  ) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownText(
            r'Take **$p$ prime** and $n\ge 2$:'
            '\n\n'
            r'- none of $n!+2,\dots,n!+n$ is prime'
            '\n'
            '- so gaps grow'
            '\n\n'
            r'$$'
            '\n'
            r'\lim_{n\to\infty} (p_{n+1}-p_n) = \infty'
            '\n'
            r'$$',
          ),
        ),
      ),
    );
    expect(find.byType(Math), findsNWidgets(4));
    expect(find.textContaining(r'$', findRichText: true), findsNothing);
    await expectNoWords(t, 'markdown math');
  });
}
