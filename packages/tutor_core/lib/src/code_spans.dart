/// Markdown code in a model turn: the parts that text repairs must not touch.
///
/// A question mark or an escape inside `inline code` or a fenced block is code,
/// not prose. An unclosed fence runs to the end; a lone backtick is plain text.
library;

// `(?![\s\S])` is the end of the text, as `$` may also be that of a line.
final _code = RegExp(r'```[\s\S]*?(?:```|(?![\s\S]))|`[^`]*`');

/// [text] cut into consecutive pieces, none empty.
List<({String text, bool isCode})> codePieces(String text) {
  final pieces = <({String text, bool isCode})>[];
  var start = 0;
  for (final found in _code.allMatches(text)) {
    if (found.start > start) {
      pieces.add((text: text.substring(start, found.start), isCode: false));
    }
    pieces.add((text: found[0]!, isCode: true));
    start = found.end;
  }
  if (start < text.length) {
    pieces.add((text: text.substring(start), isCode: false));
  }
  return pieces;
}

/// [text] with each literal `\n` outside code made a real line break: the model
/// sometimes escapes one twice.
String unescapeNewlines(String text) => [
  for (final (text: piece, :isCode) in codePieces(text))
    if (isCode) piece else piece.replaceAll(r'\n', '\n'),
].join();
