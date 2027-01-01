/// A code block inside a chat bubble (fenced code of a lesson).
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/ui/sql/data_grid.dart';

/// Behind code in a bubble: a tint, so it shows on either bubble fill and
/// keeps the ink readable.
Color bubbleCodeTint(ColorScheme scheme) =>
    scheme.onSurface.withValues(alpha: 0.08);

// No spacing inherited from the body text: more columns on a phone.
final TextStyle _mono = sqlMono.copyWith(letterSpacing: 0, wordSpacing: 0);

/// [code] with every line longer than [columns] broken, at a space if it can
/// be; what follows goes under the line's own indent, three deeper: a
/// nested line is two or four deeper. (A plain wrap starts at the left edge,
/// and the nesting is lost.)
String hangCode(String code, int columns) => [
  for (final line in code.replaceAll('\t', '    ').split('\n'))
    ..._hang(line, columns),
].join('\n');

Iterable<String> _hang(String line, int columns) sync* {
  final own = line.length - line.trimLeft().length;
  // A deep indent leaves the words at least half of the width.
  final hang = math.min(own + 3, columns ~/ 2);
  var rest = line;
  var indent = own;
  while (rest.length > columns && columns > 1) {
    final space = rest.lastIndexOf(' ', columns);
    final at = space > indent ? space : math.max(columns, indent + 1);
    yield rest.substring(0, at).trimRight();
    final more = rest.substring(at).trimLeft();
    if (more.isEmpty) return;
    rest = ' ' * hang + more;
    indent = hang;
  }
  yield rest;
}

/// The block. Not `CodeBlock`: its SelectableText would split the chat's one
/// selection, and a plain [AppWell] has the tutor bubble's own fill.
class BubbleCode extends StatelessWidget {
  /// Creates the block.
  const new(this.code, {super.key});

  /// The code.
  final String code;

  @override
  Widget build(BuildContext context) {
    final probe = TextPainter(
      text: TextSpan(text: '0', style: _mono),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final advance = probe.width;
    probe.dispose();
    final theme = Theme.of(context);
    return Theme(
      // The well's fill, made to show on a bubble.
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          surfaceContainerHighest: bubbleCodeTint(theme.colorScheme),
        ),
      ),
      child: AppWell(
        child: LayoutBuilder(
          builder: (context, box) =>
              Text(hangCode(code, box.maxWidth ~/ advance), style: _mono),
        ),
      ),
    );
  }
}
