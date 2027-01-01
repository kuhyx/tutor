/// The tutor's tiny markdown, ported from `static/app.js` (`markdown`,
/// `inline`): paragraphs split on blank lines, a block whose every line
/// starts with `- `/`* `/`1. ` is a list, and inline `**bold**`, `*em*`,
/// `` `code` ``, and LaTeX math (`$...$`, `$$...$$`, `util/math_parts.dart`)
/// as [MdStyle.math] / [MdStyle.display] spans the view draws as math. Code
/// between ``` marks is cut out first ([splitFences]) and stays verbatim.
///
/// There is no HTML path at all (DOCS-contract §10): every span is plain
/// text with a style, so model output can never become markup or a link.
library;

import 'package:flutter/foundation.dart' show immutable;
import 'package:tutor/util/math_parts.dart';

/// Inline style of a [MdSpan].
enum MdStyle {
  /// Plain text.
  plain,

  /// `**bold**`.
  bold,

  /// `*em*`.
  em,

  /// `` `code` ``.
  code,

  /// `$...$`: inline LaTeX, [MdSpan.text] without its dollars.
  math,

  /// `$$...$$`: LaTeX on its own line.
  display,
}

/// A run of text in one style.
@immutable
class MdSpan {
  /// Creates the span.
  const new(this.text, [this.style = MdStyle.plain]);

  /// The text, markers removed.
  final String text;

  /// Its style.
  final MdStyle style;

  @override
  bool operator ==(Object other) =>
      other is MdSpan && other.text == text && other.style == style;

  @override
  int get hashCode => Object.hash(text, style);

  @override
  String toString() => '${style.name}($text)';
}

/// Block kind.
enum MdBlockKind {
  /// A paragraph; each line is a hard line break.
  paragraph,

  /// A bulleted list; each line is an item.
  bullets,

  /// A numbered list; each line is an item.
  numbered,

  /// Code between ``` marks: one line of one span, its text verbatim.
  code,
}

/// One block: its lines (paragraph lines or list items) as spans.
class MdBlock {
  /// Creates the block.
  const new(this.kind, this.lines, {this.start = 1});

  /// Kind.
  final MdBlockKind kind;

  /// Lines, each a list of spans.
  final List<List<MdSpan>> lines;

  /// A numbered list's first number: a code block between two items cuts the
  /// list, and the second part counts on.
  final int start;
}

/// A fenced block: its indent, its marks, the language name's line, the code
/// up to the closing marks. Without those it runs to the end of the text (a
/// reply still being written), as `tutor/codespans.py` reads it.
final _fence = RegExp(
  r'(?:^([ \t]*))?(`{3,})(?:[^\n`]*\n)?(.*?)(?:\2`*|(?![\s\S]))',
  multiLine: true,
  dotAll: true,
);

/// [text] cut at its ``` blocks, in order: the prose between them, and their
/// code without the marks, the language name and the fence's own indent.
/// Empty pieces are left out.
List<({String text, bool code})> splitFences(String text) {
  final out = <({String text, bool code})>[];
  void add(String piece, {required bool code}) {
    if (piece.trim().isNotEmpty) out.add((text: piece, code: code));
  }

  var at = 0;
  for (final m in _fence.allMatches(text)) {
    add(text.substring(at, m.start).trim(), code: false);
    final indent = RegExp('^[ \\t]{0,${m[1]?.length ?? 0}}', multiLine: true);
    add(m[3]!.replaceAll(indent, '').trimRight(), code: true);
    at = m.end;
  }
  add(at == 0 ? text : text.substring(at).trim(), code: false);
  return out;
}

final _blankLines = RegExp(r'\n{2,}');
final _item = RegExp(r'^\s*([-*]|\d+\.)\s+');
final _numbered = RegExp(r'^\s*(\d+)\.');
final _inline = RegExp(r'(\*\*[^*]+\*\*|\*[^*]+\*|`[^`]+`)');

/// Parses [text] into blocks.
List<MdBlock> parseMarkdown(String text) => [
  for (final piece in splitFences(text))
    if (piece.code)
      MdBlock(MdBlockKind.code, [
        [MdSpan(piece.text, MdStyle.code)],
      ])
    else
      for (final block in piece.text.split(_blankLines))
        if (block.trim().isNotEmpty) _block(block),
];

MdBlock _block(String block) {
  final lines = _joinDisplay(block.split('\n'));
  if (lines.every(_item.hasMatch)) {
    final number = _numbered.firstMatch(lines.first)?[1];
    return MdBlock(
      number == null ? MdBlockKind.bullets : MdBlockKind.numbered,
      [for (final l in lines) parseInline(l.replaceFirst(_item, ''))],
      start: int.tryParse(number ?? '') ?? 1,
    );
  }
  return MdBlock(MdBlockKind.paragraph, [
    for (final l in lines) parseInline(l),
  ]);
}

/// [lines] with a `$$` block that spans several lines joined into one, so
/// its math draws as one formula.
List<String> _joinDisplay(List<String> lines) {
  final out = <String>[];
  for (final l in lines) {
    final open = out.isNotEmpty && r'$$'.allMatches(out.last).length.isOdd;
    if (open) {
      out.last = '${out.last} $l';
    } else {
      out.add(l);
    }
  }
  return out;
}

/// First character of the private-use run that stands for the line's math
/// while the inline markers are read.
const _slot = 0xE000;

/// Splits one line into styled spans. Math is cut out first (a `*` or a
/// backtick in TeX stays TeX) and put back as math spans; inside `code`
/// it is put back as its source.
List<MdSpan> parseInline(String line) {
  if (!line.contains(r'$')) return _inlineMarkers(line);
  final maths = <MathPart>[];
  final masked = StringBuffer();
  for (final p in mathParts(line)) {
    if (p.tex) {
      masked.writeCharCode(_slot + maths.length);
      maths.add(p);
    } else {
      masked.write(p.text);
    }
  }
  if (maths.isEmpty) return _inlineMarkers(line);
  return [
    for (final s in _inlineMarkers(masked.toString())) ..._unmask(s, maths),
  ];
}

/// [s] with its math slots put back from [maths].
List<MdSpan> _unmask(MdSpan s, List<MathPart> maths) {
  MathPart? at(int unit) {
    final i = unit - _slot;
    return i >= 0 && i < maths.length ? maths[i] : null;
  }

  if (s.style == MdStyle.code) {
    final text = s.text.codeUnits.map(
      (u) => at(u)?.toString() ?? String.fromCharCode(u),
    );
    return [MdSpan(text.join(), MdStyle.code)];
  }
  final out = <MdSpan>[];
  final words = StringBuffer();
  void flush() {
    if (words.isNotEmpty) out.add(MdSpan(words.toString(), s.style));
    words.clear();
  }

  for (final u in s.text.codeUnits) {
    final m = at(u);
    if (m == null) {
      words.writeCharCode(u);
    } else {
      flush();
      out.add(MdSpan(m.text, m.display ? MdStyle.display : MdStyle.math));
    }
  }
  flush();
  return out;
}

List<MdSpan> _inlineMarkers(String line) {
  final out = <MdSpan>[];
  var at = 0;
  for (final m in _inline.allMatches(line)) {
    if (m.start > at) out.add(MdSpan(line.substring(at, m.start)));
    out.add(_styled(m.group(0)!));
    at = m.end;
  }
  if (at < line.length) out.add(MdSpan(line.substring(at)));
  return out;
}

MdSpan _styled(String part) {
  if (part.startsWith('**')) {
    return MdSpan(part.substring(2, part.length - 2), MdStyle.bold);
  }
  if (part.startsWith('`')) {
    return MdSpan(part.substring(1, part.length - 1), MdStyle.code);
  }
  // `*x*`: the regex guarantees at least one char between the stars.
  return MdSpan(part.substring(1, part.length - 1), MdStyle.em);
}
