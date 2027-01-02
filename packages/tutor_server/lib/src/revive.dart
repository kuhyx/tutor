/// What a new program needs when the old one was gone before a prompt.
///
/// Claude Code can end between two turns. Nothing was sent then, so the prompt
/// can go to a new program, once. That one knows nothing: [SessionMemory]
/// holds what the old one was told and answered, and puts it first.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';

/// Stands for a picture in the transcript.
const imageNote = '[an image was attached here]';

/// The first words of a transcript.
const reviveHead =
    '[app] The process that held this conversation ended, so you are a fresh '
    'one. Below is everything it was sent and answered, oldest first. Carry on '
    'from its last answer: do not greet again or re-ask what was answered. The '
    'newest message follows the transcript.';

const _mostLines = 20;

/// A prompt, a text or blocks, as plain text.
String promptText(Object prompt) {
  if (prompt is! List) return '$prompt';
  return [
    for (final block in prompt.cast<Json>())
      if (block['type'] == 'text')
        pythonStrOf(block['text'] ?? '')
      else
        imageNote,
  ].where((part) => part.isNotEmpty).join('\n\n');
}

/// One conversation as text, for the program that has to take it over.
class SessionMemory {
  final List<(String, String)> _turns = [];

  /// Whether the program that held the turns is gone.
  bool isLost = false;

  /// The running program answered [prompt]: now it holds the conversation.
  void answered(Object prompt, String reply) {
    _turns.add((promptText(prompt), reply));
    isLost = false;
  }

  /// [prompt], after the conversation if its program was lost.
  Object lead(Object prompt) {
    if (!isLost || _turns.isEmpty) return prompt;
    final said = [
      for (final (sent, reply) in _turns) 'SENT:\n$sent\n\nYOU:\n$reply',
    ].join('\n\n');
    final recap = '$reviveHead\n<transcript>\n$said\n</transcript>\n\n';
    return prompt is List
        ? [
            {'type': 'text', 'text': recap},
            ...prompt,
          ]
        : '$recap$prompt';
  }
}

/// The last lines that the program wrote on stderr, for the log.
class StderrTail {
  final List<String> _lines = [];

  /// Keeps one more line.
  void add(String line) {
    if (_lines.length == _mostLines) _lines.removeAt(0);
    _lines.add(line.replaceFirst(RegExp('[$pythonSpaceClass]+\$'), ''));
  }

  /// The lines so far; the next program starts with none.
  String take() {
    final text = _lines.join('\n');
    _lines.clear();
    return text.isEmpty ? '(none)' : text;
  }
}
