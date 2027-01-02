/// What the model thought and did during one turn; only to show it.
///
/// Thinking comes in pieces and each tool call as a block. The trace is stored
/// with the turn and published, but the model never gets it back. While the
/// text of the reply streams, [Trace.draft] holds it, but only for a turn that
/// asks for no picture: the picture check may write any other one again.
library;

import 'package:claude_agent/claude_agent.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/draft_scan.dart';
import 'package:tutor_server/src/python_text.dart';

/// So much of the thinking is kept: a message has to stay under 24 KB.
const thinkingCap = 8000;

/// So many tool calls are kept.
const toolsCap = 30;

/// So much of the input of a tool call is shown.
const inputCap = 150;

/// The tool through which the program hands back the turn: not research.
const _answerTool = 'StructuredOutput';

/// The one input that says what a tool call is about.
const _inputKeys = {
  'WebSearch': 'query',
  'WebFetch': 'url',
  'Bash': 'command',
  'Read': 'file_path',
  'Grep': 'pattern',
  'Glob': 'pattern',
};
const _break = '\n\n';

/// One step of a trace: `kind`, and `text` or `name` and `input`.
typedef TraceStep = Map<String, String>;

/// The input of one tool call that is worth showing, on one line.
String toolSummary(String name, Map<String, Object?> input) {
  var value = input[_inputKeys[name] ?? ''];
  if (value is! String) value = input.values.whereType<String>().firstOrNull;
  final line = splitWords(value as String? ?? '').join(' ');
  return lengthOf(line) > inputCap
      ? '${firstChars(line, inputCap - 1)}…'
      : line;
}

/// [chunks] with the pieces of one thought put together.
List<TraceStep> traceSteps(Iterable<TraceStep> chunks) {
  final steps = <TraceStep>[];
  for (final chunk in chunks) {
    final last = steps.lastOrNull;
    if (chunk['kind'] == 'thinking' && last?['kind'] == 'thinking') {
      steps.last = {...?last, 'text': '${last?['text']}${chunk['text']}'};
    } else {
      steps.add({...chunk});
    }
  }
  return steps;
}

/// The thinking and the tool calls of one turn.
class Trace {
  /// An empty one; [warn] is for a draft that cannot be read.
  new({required this.warn}) : _scan = DraftScanner(warn: warn);

  /// Gets a text for the log.
  final void Function(String) warn;

  /// What came, piece by piece.
  final List<TraceStep> chunks = [];

  /// The reply so far.
  String draft = '';

  /// One more each time that the program asks the model for its output again.
  int draftEpoch = 0;

  DraftScanner _scan;
  int _thinking = 0;
  int _tools = 0;
  bool _isStreamed = false; // whole blocks say the same again
  Object? _answerBlock;

  /// The steps so far.
  List<TraceStep> get steps => traceSteps(chunks);

  /// Takes one message; true when the trace changed.
  bool feed(ClaudeMessage message) {
    // A subagent has its own stream.
    if (pythonTruthOf(message['parent_tool_use_id'])) return false;
    switch (message) {
      case {'type': 'stream_event', 'event': final ClaudeMessage event}:
        return _event(event);
      case {
        'type': 'assistant',
        'message': {'content': final List<Object?> blocks},
      }:
        var hasChanged = false;
        for (final block in blocks.whereType<ClaudeMessage>()) {
          if (_block(block)) hasChanged = true;
        }
        return hasChanged;
    }
    return false;
  }

  bool _event(ClaudeMessage event) {
    switch (event) {
      case {
        'type': 'content_block_start',
        'content_block': {'type': 'tool_use', 'name': _answerTool},
      }:
        return _answerStarts(event['index']);
      case {
        'type': 'content_block_start',
        'content_block': {'type': 'thinking'},
      }:
        return _isThinking && _think(_break);
      case {
            'type': 'content_block_delta',
            'delta': {'type': 'input_json_delta'} && final ClaudeMessage delta,
          }
          when _answerBlock != null && event['index'] == _answerBlock:
        return _answerGrows(pythonStrOf(delta['partial_json'] ?? ''));
      case {
        'type': 'content_block_delta',
        'delta': {'type': 'thinking_delta'} && final ClaudeMessage delta,
      }:
        _isStreamed = true;
        return _think(pythonStrOf(delta['thinking'] ?? ''));
    }
    return false;
  }

  bool _answerStarts(Object? index) {
    final wasShown = draft.isNotEmpty;
    _answerBlock = index is int ? index : null;
    _scan = DraftScanner(warn: warn);
    draftEpoch++;
    draft = '';
    return wasShown;
  }

  bool _answerGrows(String piece) {
    _scan.feed(piece);
    final text = _scan.draft;
    if (lengthOf(text) <= lengthOf(draft)) return false;
    draft = text;
    return true;
  }

  bool _block(ClaudeMessage block) {
    switch (block) {
      case {'type': 'thinking', 'thinking': final String text}:
        if (_isStreamed || text.isEmpty) return false;
        return _think('${_isThinking ? _break : ''}$text');
      case {'type': 'tool_use', 'name': final String name}
          when name != _answerTool && _tools < toolsCap:
        _tools++;
        final input = switch (block['input']) {
          final ClaudeMessage input => input,
          _ => const <String, Object?>{},
        };
        chunks.add({
          'kind': 'tool',
          'name': name,
          'input': toolSummary(name, input),
        });
        return true;
    }
    return false;
  }

  bool get _isThinking => chunks.lastOrNull?['kind'] == 'thinking';

  bool _think(String text) {
    final room = thinkingCap - _thinking;
    if (text.isEmpty || room <= 0) return false;
    final length = lengthOf(text);
    _thinking += length > room ? room : length;
    chunks.add({
      'kind': 'thinking',
      'text': length > room ? '${firstChars(text, room)}…' : text,
    });
    return true;
  }
}

/// Reads one turn: its messages and the steps of its trace.
///
/// [onTrace] sees the trace each time it grows. It runs while the program is
/// read, so it must only take note.
Future<(List<ClaudeMessage>, List<TraceStep>)> readTurn(
  Stream<ClaudeMessage> turn, {
  required void Function(String) warn,
  void Function(Trace)? onTrace,
}) async {
  final trace = Trace(warn: warn);
  final messages = <ClaudeMessage>[];
  await for (final message in turn) {
    messages.add(message);
    if (trace.feed(message)) onTrace?.call(trace);
  }
  return (messages, trace.steps);
}
