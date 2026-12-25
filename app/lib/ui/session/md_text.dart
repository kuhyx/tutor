/// Renders the tutor's tiny markdown (`session/markdown.dart`) as text
/// spans. Plain Text.rich: the chat's one SelectionArea makes it selectable,
/// across blocks and messages (a SelectableText per block would split it).
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/session/markdown.dart';
import 'package:tutor/ui/sql/data_grid.dart';
import 'package:tutor/util/math_parts.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/math_spans.dart';

/// Markdown text.
class MarkdownText extends StatelessWidget {
  /// Creates the text.
  const new(this.text, {super.key});

  /// Source.
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    List<InlineSpan> line(List<MdSpan> l) => mdInlineSpans(l, scheme);
    final blocks = parseMarkdown(text);
    // The tutor's (or kuhy's) own words: content.
    return ContentScope(child: _blocks(blocks, line));
  }

  Widget _blocks(
    List<MdBlock> blocks,
    List<InlineSpan> Function(List<MdSpan>) line,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final b in blocks)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: b.kind == MdBlockKind.paragraph
                ? Text.rich(
                    TextSpan(
                      children: [
                        for (final (i, l) in b.lines.indexed) ...[
                          if (i > 0) const TextSpan(text: '\n'),
                          ...line(l),
                        ],
                      ],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (i, l) in b.lines.indexed)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: AppSpacing.lg,
                              child: Text(
                                b.kind == MdBlockKind.numbered
                                    ? '${i + 1}.'
                                    : '•',
                              ),
                            ),
                            Expanded(
                              child: Text.rich(TextSpan(children: line(l))),
                            ),
                          ],
                        ),
                    ],
                  ),
          ),
      ],
    );
  }
}

/// [spans] as text spans, styled as [MarkdownText] styles them; math as
/// LaTeX ([inline]: `$$` math in the line too, for a one-line preview).
List<InlineSpan> mdInlineSpans(
  List<MdSpan> spans,
  ColorScheme scheme, {
  bool inline = false,
}) {
  final code = TextStyle(
    fontFamily: kMonoFamily,
    fontFamilyFallback: const ['monospace'],
    // A tint, so it shows on either bubble fill and keeps the ink readable.
    backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
  );
  return [
    for (final s in spans)
      switch (s.style) {
        MdStyle.math || MdStyle.display => mathSpan(
          MathPart(s.text, tex: true, display: s.style == MdStyle.display),
          inline: inline,
        ),
        MdStyle.plain => TextSpan(text: s.text),
        MdStyle.bold => TextSpan(
          text: s.text,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        MdStyle.em => TextSpan(
          text: s.text,
          style: const TextStyle(fontStyle: FontStyle.italic),
        ),
        MdStyle.code => TextSpan(text: s.text, style: code),
      },
  ];
}
