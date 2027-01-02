/// Splitting at the commas that are not inside brackets or quotes.
library;

import 'package:python_compat/python_compat.dart';

/// The parts of [text] between its outer commas.
List<String> splitTopLevel(String text) {
  final parts = <String>[];
  var (depth, quote, escaped, start) = (0, '', false, 0);
  for (var at = 0; at < text.length; at++) {
    final sign = text[at];
    if (escaped) {
      escaped = false;
    } else if (quote.isNotEmpty) {
      escaped = sign == r'\';
      if (sign == quote) quote = '';
    } else if (sign == '"' || sign == "'") {
      quote = sign;
    } else if ('([{<'.contains(sign)) {
      depth++;
    } else if (')]}>'.contains(sign)) {
      // Not the end of an arrow: `=>`, `->`.
      final arrow = sign == '>' && at > 0 && '=-'.contains(text[at - 1]);
      if (!arrow && depth > 0) depth--;
    } else if (sign == ',' && depth == 0) {
      parts.add(text.substring(start, at));
      start = at + 1;
    }
  }
  return [...parts, text.substring(start)].map(pythonStrip).toList();
}
