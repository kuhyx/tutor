/// LaTeX math as inline spans: `$...$` drawn in the line, `$$...$$` as a
/// full-width line of its own, by flutter_math_fork. `ContentText` and the
/// tutor's markdown (`ui/session/md_text.dart`) both draw math through
/// here, so every content text on screen draws it the same way.
library;

import 'package:flutter_math_fork/flutter_math.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/util/math_parts.dart';

/// [parts] as spans: words as [TextSpan]s in [words] style, math as
/// [WidgetSpan]s drawn in [base] (null: the surrounding default style).
/// [inline] draws `$$` math in the line too (a one-line, ellipsised text).
List<InlineSpan> mathSpans(
  Iterable<MathPart> parts, {
  TextStyle? base,
  TextStyle? words,
  bool inline = false,
}) => [
  for (final p in parts)
    if (!p.tex)
      TextSpan(text: p.text, style: words)
    else
      mathSpan(p, base: base, inline: inline),
];

/// One math [part] as a [WidgetSpan] (see [mathSpans]).
WidgetSpan mathSpan(MathPart part, {TextStyle? base, bool inline = false}) {
  final display = part.display && !inline;
  return WidgetSpan(
    alignment: display
        ? PlaceholderAlignment.middle
        : PlaceholderAlignment.baseline,
    baseline: TextBaseline.alphabetic,
    child: display
        ? _Display(part.text, base)
        : _tex(MathPart(part.text, tex: true), base),
  );
}

Widget _tex(MathPart part, TextStyle? style) => Math.tex(
  part.text,
  mathStyle: part.display ? MathStyle.display : MathStyle.text,
  textStyle: style,
  onErrorFallback: (_) => Text(part.toString(), style: style),
);

/// A `$$` line: full width, scrolling sideways when too wide.
class _Display extends StatelessWidget {
  const new(this.tex, this.style);

  final String tex;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: _tex(MathPart(tex, tex: true, display: true), style),
    ),
  );
}
