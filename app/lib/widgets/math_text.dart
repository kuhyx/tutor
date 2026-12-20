/// Card text with LaTeX math: `$...$` inline, `$$...$$` as its own line,
/// drawn by flutter_math_fork (`widgets/math_spans.dart`); the words around
/// it as [ContentText], which now draws math itself.
///
/// A single `$` opens math only when a non-space follows it and closes it
/// only after a non-space, with no digit right after (pandoc's rule), so
/// "costs $5 or $10" stays words; `\$` is a plain dollar. TeX the parser
/// refuses shows as its source, never as a blank.
library;

import 'package:material_ui/material_ui.dart';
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
  Widget build(BuildContext context) => ContentText(data, style: style);
}
