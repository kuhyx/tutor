/// Card text with LaTeX math: `$...$` inline, `$$...$$` as its own line,
/// drawn by flutter_math_fork; the words around it as [ContentText].
///
/// A single `$` opens math only when a non-space follows it and closes it
/// only after a non-space, with no digit right after (pandoc's rule), so
/// "costs $5 or $10" stays words; `\$` is a plain dollar. TeX the parser
/// refuses shows as its source, never as a blank.
library;

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:tutor/widgets/content_text.dart';

/// One run of card text: words, or TeX to draw.
@immutable
class MathPart {
  /// A run of [text]; [tex] for math, [display] for a `$$` line.
  const new(this.text, {this.tex = false, this.display = false});

  /// The words, or the TeX source without its dollars.
  final String text;

  /// Math, not words.
  final bool tex;

  /// `$$...$$`: its own line.
  final bool display;

  @override
  bool operator ==(Object other) =>
      other is MathPart &&
      other.text == text &&
      other.tex == tex &&
      other.display == display;

  @override
  int get hashCode => Object.hash(text, tex, display);

  @override
  String toString() => display ? '\$\$$text\$\$' : (tex ? '\$$text\$' : text);
}

final _digit = RegExp(r'\d');
final _space = RegExp(r'\s');

/// Where the inline math opened just before [from] closes, or null.
int? _closing(String text, int from) {
  if (from >= text.length || _space.hasMatch(text[from])) return null;
  for (var j = from; j < text.length; j++) {
    if (text[j] == r'\') {
      j++; // an escaped character (`\$`, `\\`) is TeX, never the end
      continue;
    }
    if (text[j] != r'$' || j == from) continue;
    final spaced = _space.hasMatch(text[j - 1]);
    final digit = j + 1 < text.length && _digit.hasMatch(text[j + 1]);
    if (!spaced && !digit) return j;
  }
  return null;
}

/// [text] split into words and math, in order (empty runs left out).
List<MathPart> mathParts(String text) {
  final parts = <MathPart>[];
  final words = StringBuffer();
  void flush() {
    if (words.isNotEmpty) parts.add(MathPart(words.toString()));
    words.clear();
  }

  var i = 0;
  while (i < text.length) {
    if (text.startsWith(r'\$', i)) {
      words.write(r'$');
      i += 2;
      continue;
    }
    if (text.startsWith(r'$$', i)) {
      final end = text.indexOf(r'$$', i + 2);
      final tex = end < 0 ? '' : text.substring(i + 2, end).trim();
      if (tex.isNotEmpty) {
        flush();
        parts.add(MathPart(tex, tex: true, display: true));
        i = end + 2;
        continue;
      }
    } else if (text[i] == r'$') {
      final end = _closing(text, i + 1);
      if (end != null) {
        flush();
        parts.add(MathPart(text.substring(i + 1, end), tex: true));
        i = end + 1;
        continue;
      }
    }
    words.write(text[i]);
    i++;
  }
  flush();
  return parts;
}

/// [data] as content text, its math drawn as LaTeX.
class MathText extends StatelessWidget {
  /// Shows [data] in [style].
  const new(this.data, {this.style, super.key});

  /// The card text.
  final String data;

  /// As [Text.style].
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final parts = mathParts(data);
    if (!parts.any((p) => p.tex)) return ContentText(data, style: style);
    final base = DefaultTextStyle.of(context).style.merge(style);
    return ContentText.rich(
      TextSpan(
        children: [
          for (final p in parts)
            if (!p.tex)
              TextSpan(text: p.text)
            else
              WidgetSpan(
                alignment: p.display
                    ? PlaceholderAlignment.middle
                    : PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: p.display ? _Display(p.text, base) : _tex(p, base),
              ),
        ],
      ),
      style: style,
    );
  }
}

Widget _tex(MathPart part, TextStyle style) => Math.tex(
  part.text,
  mathStyle: part.display ? MathStyle.display : MathStyle.text,
  textStyle: style,
  onErrorFallback: (_) => Text(part.toString(), style: style),
);

/// A `$$` line: full width, scrolling sideways when too wide.
class _Display extends StatelessWidget {
  const new(this.tex, this.style);

  final String tex;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: _tex(MathPart(tex, tex: true, display: true), style),
    ),
  );
}
