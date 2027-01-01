/// Text that can be selected, without the text field that a `SelectableText`
/// is to a screen reader: a target of one line, under 44 px (WCAG 2.5.5).
library;

import 'package:material_ui/material_ui.dart';
import 'package:tutor/widgets/content_text.dart';

/// [text] in a selection area of its own.
class Selectable extends StatelessWidget {
  /// Creates the text.
  const new(this.text, {this.style, this.textScaler, super.key});

  /// What is shown.
  final String text;

  /// Its style.
  final TextStyle? style;

  /// Its scale; null = that of the page.
  final TextScaler? textScaler;

  @override
  Widget build(BuildContext context) {
    final scaler = textScaler;
    final content = ContentText(text, style: style, math: false);
    return SelectionArea(
      child: scaler == null
          ? content
          : MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: scaler),
              child: content,
            ),
    );
  }
}
