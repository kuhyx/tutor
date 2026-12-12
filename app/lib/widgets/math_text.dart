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
import 'package:tutor/util/math_parts.dart';
import 'package:tutor/widgets/content_text.dart';

export 'package:tutor/util/math_parts.dart' show MathPart, mathParts;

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
