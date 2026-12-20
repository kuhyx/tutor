/// Content text: words kuhy or the tutor wrote, which the app only shows
/// (deck cards, tutor replies, typed messages, subject / module / plan /
/// card names, session ids). Everything else on screen is text-free
/// (textgate); `test/ui/no_words_test.dart` allows letters only under a
/// [ContentText] or a [ContentScope].
///
/// Content text draws its LaTeX math (`$...$`, `$$...$$`, see
/// `util/math_parts.dart`) wherever it shows: a card front in the session
/// bar, a tutor question, a plan summary. Text in the code font (SQL, run
/// output) and text passed `math: false` (shell commands) stay verbatim.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tutor/ui/sql/data_grid.dart' show kMonoFamily;
import 'package:tutor/util/math_parts.dart';
import 'package:tutor/widgets/math_spans.dart';

/// Marks a subtree whose painted words are content (markdown bodies,
/// selectable replies, rich card text).
class ContentScope extends StatelessWidget {
  /// Creates the marker around [child].
  const new({required this.child, super.key});

  /// The content.
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// A [Text] whose words are content.
class ContentText extends StatelessWidget {
  /// Shows [data].
  const new(
    String this.data, {
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.softWrap,
    this.math = true,
    super.key,
  }) : span = null;

  /// Shows a rich [span] (all of it content).
  const new rich(
    InlineSpan this.span, {
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.softWrap,
    super.key,
  }) : data = null,
       math = false;

  /// The plain text, or null for [span].
  final String? data;

  /// The rich text, or null for [data].
  final InlineSpan? span;

  /// As [Text.style].
  final TextStyle? style;

  /// As [Text.maxLines].
  final int? maxLines;

  /// As [Text.overflow].
  final TextOverflow? overflow;

  /// As [Text.textAlign].
  final TextAlign? textAlign;

  /// As [Text.softWrap].
  final bool? softWrap;

  /// Draws [data]'s `$` math as LaTeX (unless [style] is the code font).
  final bool math;

  @override
  Widget build(BuildContext context) {
    final rich = span ?? _math(context);
    return rich == null
        ? Text(
            data!,
            style: style,
            maxLines: maxLines,
            overflow: overflow,
            textAlign: textAlign,
            softWrap: softWrap,
          )
        : Text.rich(
            rich,
            style: style,
            maxLines: maxLines,
            overflow: overflow,
            textAlign: textAlign,
            softWrap: softWrap,
          );
  }

  /// [data] with its math drawn, or null when it has none to draw.
  InlineSpan? _math(BuildContext context) {
    final text = data!;
    if (!math || !text.contains(r'$')) return null;
    if (style?.fontFamily == kMonoFamily) return null;
    final parts = mathParts(text);
    if (!parts.any((p) => p.tex)) return null;
    final base = DefaultTextStyle.of(context).style.merge(style);
    final oneLine = maxLines == 1;
    return TextSpan(
      children: mathSpans(parts, base: base, inline: oneLine),
    );
  }
}
