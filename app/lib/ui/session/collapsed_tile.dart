/// The tutor's latest message while the phone keyboard is open: just its
/// last line, a tap shows the whole message (the keyboard leaves little
/// room, and the last line is usually the ask). One rendered line: a long
/// last paragraph is cut with an ellipsis, not wrapped.
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/message.dart';
import 'package:tutor/session/markdown.dart';
import 'package:tutor/ui/session/md_text.dart';
import 'package:tutor/widgets/content_text.dart';

/// The last non-blank line of [text] ('' when there is none): of its prose,
/// as a closing brace says nothing; of its code only when it is all code.
String lastLineOf(String text) {
  final pieces = splitFences(text);
  final prose = pieces.where((p) => !p.code);
  return (prose.isEmpty ? pieces : prose)
      .expand((p) => p.text.split('\n'))
      .map((l) => l.trimRight())
      .lastWhere((l) => l.trim().isNotEmpty, orElse: () => '');
}

/// [full] folded to its last line until tapped.
class CollapsedTile extends StatefulWidget {
  /// Creates the tile; [full] is the normal tile, shown once expanded.
  const new({required this.message, required this.full, super.key});

  /// The tutor message.
  final Message message;

  /// The normal, full tile.
  final Widget full;

  @override
  State<CollapsedTile> createState() => _CollapsedTileState();
}

/// Spoken only (screen readers); the tile itself paints no words.
const _semanticLabel = 'Show the whole tutor message';

class _CollapsedTileState extends State<CollapsedTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final line = lastLineOf(widget.message.text);
    if (_open || line.isEmpty) return widget.full;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: _semanticLabel,
      child: AppCard(
        onTap: () => setState(() => _open = true),
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        padding: const EdgeInsets.all(AppSpacing.sm),
        // Full width, as a message is.
        child: SizedBox(
          width: double.infinity,
          // No chevron (kuhy, 2026-11-10): the whole tile is the tap.
          child: ContentText.rich(
            TextSpan(
              children: mdInlineSpans(parseInline(line), scheme, inline: true),
            ),
            key: const ValueKey('collapsed-line'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}
