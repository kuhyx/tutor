/// A message never refers to a picture that is not there.
library;

import 'package:python_compat/python_compat.dart';

/// What is added when the text cannot do without its mention of a picture.
const noPictureNotice =
    '(No picture could be shown with this message, so ignore any mention of '
    'one and answer from the text.)';

final RegExp _picture = pythonRegExp(
  r'\b(pictures?|images?|photos?|photographs?|pics?|illustrations?)\b',
  ignoreCase: true,
);
final RegExp _diagram = pythonRegExp(r'\bdiagrams?\b', ignoreCase: true);
// The prompt's words for a `figure`; "figure out" is none.
final RegExp _figure = pythonRegExp(
  r'\b(figure (below|above|here)|(this|the) figure|sliders?)\b',
  ignoreCase: true,
);
final RegExp _sentenceEnd = pythonRegExp(r'(?<=[.!?])\s+');
final _gap = RegExp(r'\n{3,}');

/// [text] without the sentences about what is not attached.
///
/// If that would leave nothing or drop the question, the text stays whole and
/// [noPictureNotice] follows it.
String guardUnseen(
  String text, {
  required bool hasDiagram,
  bool hasPicture = false,
  bool isFigureMissing = false,
}) {
  bool mentions(String part) =>
      (!hasPicture && _picture.hasMatch(part)) ||
      (!hasDiagram && _diagram.hasMatch(part)) ||
      (isFigureMissing && _figure.hasMatch(part));

  if (!mentions(text)) return text;
  final lines = <String>[];
  for (final line in text.split('\n')) {
    final kept = line.split(_sentenceEnd).where((part) => !mentions(part));
    if (kept.isNotEmpty || pythonStrip(line).isEmpty) lines.add(kept.join(' '));
  }
  final cleaned = pythonStrip(lines.join('\n').replaceAll(_gap, '\n\n'));
  return cleaned.isEmpty || (text.contains('?') && !cleaned.contains('?'))
      ? '$text\n\n$noPictureNotice'
      : cleaned;
}
