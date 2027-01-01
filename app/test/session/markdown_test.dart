import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/session/markdown.dart';

void main() {
  test('paragraphs keep line breaks and inline styles', () {
    final blocks = parseMarkdown('A **bold** *em* `code` end\nnext\n\n\nB');
    expect(blocks, hasLength(2));
    expect(blocks.first.kind, MdBlockKind.paragraph);
    expect(blocks.first.lines.first, [
      const MdSpan('A '),
      const MdSpan('bold', MdStyle.bold),
      const MdSpan(' '),
      const MdSpan('em', MdStyle.em),
      const MdSpan(' '),
      const MdSpan('code', MdStyle.code),
      const MdSpan(' end'),
    ]);
    expect(blocks.first.lines[1], [const MdSpan('next')]);
    expect(blocks.last.lines.single.single.text, 'B');
  });

  test('lists: bullets and numbered; a mixed block stays a paragraph', () {
    final b = parseMarkdown('- one\n* two\n\n1. a\n2. b\n\n- x\nplain');
    expect(b.map((x) => x.kind), [
      MdBlockKind.bullets,
      MdBlockKind.numbered,
      MdBlockKind.paragraph,
    ]);
    expect(b[0].lines.map((l) => l.single.text), ['one', 'two']);
    expect(b[1].lines.map((l) => l.single.text), ['a', 'b']);
  });

  List<(String, bool)> cut(String text) => [
    for (final p in splitFences(text)) (p.text, p.code),
  ];

  test('splitFences: marks and language go, indents stay', () {
    expect(cut('Trace:\n\n```ts\n  a {\n\n    b\n  }\n```\n\nWhat is b?'), [
      ('Trace:', false),
      ('  a {\n\n    b\n  }', true),
      ('What is b?', false),
    ]);
    expect(cut('```c++ title="x"\nint a;\n```'), [('int a;', true)]);
    expect(cut('Run ```x = 1``` now'), [
      ('Run', false),
      ('x = 1', true),
      ('now', false),
    ]);
    expect(cut('````md\n```ts\na\n```\n````'), [('```ts\na\n```', true)]);
    // No fence: the text as it is.
    expect(cut(' a `b`\n'), [(' a `b`\n', false)]);
  });

  test('splitFences: a fence inside a list item loses its own indent', () {
    expect(cut('- Trace:\n  ```ts\n  a {\n    b\n  }\n  ```'), [
      ('- Trace:', false),
      ('a {\n  b\n}', true),
    ]);
  });

  test('splitFences: an open fence runs to the end (a draft)', () {
    expect(cut('So:\n```ts\nconst a'), [('So:', false), ('const a', true)]);
    expect(cut('So:\n```ts\n'), [('So:', false)]);
    expect(cut('So:\n```'), [('So:', false)]);
  });

  test('code stays verbatim; a list counts on after it', () {
    final b = parseMarkdown(
      '1. one\n```ts\n- `\${a}` **b** \$c\$\n\n1. x\n```\n2. two\n3. three',
    );
    expect(b.map((x) => x.kind), [
      MdBlockKind.numbered,
      MdBlockKind.code,
      MdBlockKind.numbered,
    ]);
    expect(
      b[1].lines.single.single,
      const MdSpan('- `\${a}` **b** \$c\$\n\n1. x', MdStyle.code),
    );
    expect(b.map((x) => x.start), [1, 1, 2]);
  });

  test('no HTML path: tags stay literal text; blank text has no blocks', () {
    final spans = parseInline('<b>x</b> **');
    expect(spans.single, const MdSpan('<b>x</b> **'));
    expect(parseMarkdown('  \n\n '), isEmpty);
    expect(parseInline(''), isEmpty);
  });

  test('MdSpan equality and toString', () {
    expect(const MdSpan('a').hashCode, const MdSpan('a').hashCode);
    expect(const MdSpan('a') == const MdSpan('a', MdStyle.em), isFalse);
    expect(const MdSpan('a', MdStyle.code).toString(), 'code(a)');
  });

  test('math is its own span; a star or backtick in TeX stays TeX', () {
    expect(parseInline(r'Is $a*b*c$ **odd** for $n$?'), [
      const MdSpan('Is '),
      const MdSpan('a*b*c', MdStyle.math),
      const MdSpan(' '),
      const MdSpan('odd', MdStyle.bold),
      const MdSpan(' for '),
      const MdSpan('n', MdStyle.math),
      const MdSpan('?'),
    ]);
    expect(parseInline(r'**sum $s_n$**'), [
      const MdSpan('sum ', MdStyle.bold),
      const MdSpan('s_n', MdStyle.math),
    ]);
    expect(parseInline(r'run `echo $x$` then $$e^{i\pi}=-1$$'), [
      const MdSpan('run '),
      const MdSpan(r'echo $x$', MdStyle.code),
      const MdSpan(' then '),
      const MdSpan(r'e^{i\pi}=-1', MdStyle.display),
    ]);
    expect(parseInline(r'It costs $5 or $10.'), [
      const MdSpan(r'It costs $5 or $10.'),
    ]);
  });

  test(r'a $$ block over several lines is one formula', () {
    final b = parseMarkdown('So\n\$\$\n\\sum_p 1/p\n\$\$\ndiverges');
    expect(b.single.lines, [
      [const MdSpan('So')],
      [const MdSpan(r'\sum_p 1/p', MdStyle.display)],
      [const MdSpan('diverges')],
    ]);
  });
}
