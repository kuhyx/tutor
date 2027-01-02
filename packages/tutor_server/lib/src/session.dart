/// One conversation with Claude, in a program of its own.
///
/// The program lives as long as the conversation. Questions wait in a queue
/// and are asked one after the other.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:claude_agent/claude_agent.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/model_fault.dart';
import 'package:tutor_server/src/model_host.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/revive.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/tiers.dart';
import 'package:tutor_server/src/trace.dart';
import 'package:tutor_server/src/turn.dart';

/// Who wrote a reply.
enum Backend {
  /// Claude.
  claude,

  /// A free model behind the gateway.
  free,

  /// The model on this computer.
  local;

  /// Whether Claude has to check its work.
  bool get isWeak => this != claude;
}

/// The model gave no turn that can be used.
class SessionError implements Exception {
  /// With what is wrong.
  const new(this.message);

  /// What is wrong.
  final String message;

  @override
  String toString() => message;
}

/// What one call gave back, and what shows how the program was set up.
class Reply {
  /// With the [structured] answer or the [text].
  const new({
    this.structured,
    this.text = '',
    this.init = const {},
    this.hookEvents = 0,
    this.cost = 0,
    this.steps = const [],
  });

  /// Reads the [messages] of a whole turn; an outage or an error is thrown.
  factory read(List<ClaudeMessage> messages, List<TraceStep> steps) {
    if (outageOf(messages) case final down?) throw down;
    var init = const <String, Object?>{};
    var hookEvents = 0;
    var result = const <String, Object?>{};
    for (final message in messages) {
      switch (message) {
        case {'type': 'system', 'subtype': 'init'}:
          init = message;
        case {'type': 'system', 'subtype': final String kind}
            when kind.contains('hook'):
          hookEvents++;
        case {'type': 'result', 'is_error': true}:
          final parts = ['subtype', 'errors', 'result'];
          final said = [for (final part in parts) pythonStrOf(message[part])];
          throw SessionError('model error: ${said.join(' ')}');
        case {'type': 'result'}:
          result = message;
      }
    }
    return Reply(
      structured: result['structured_output'],
      text: result['result'] as String? ?? '',
      init: init,
      hookEvents: hookEvents,
      cost: (result['total_cost_usd'] as num?)?.toDouble() ?? 0,
      steps: steps,
    );
  }

  /// The answer that fits the schema, if there is one.
  final Object? structured;

  /// The answer as text.
  final String text;

  /// The first message of the program: its tools, its version.
  final Json init;

  /// How many hooks of the user's own setup ran: none.
  final int hookEvents;

  /// In dollars.
  final double cost;

  /// What the model thought and did; only to show it.
  final List<TraceStep> steps;
}

/// Gets a trace each time it grows; it may only take note.
typedef TraceObserver = void Function(Trace trace);

class _Ask {
  new(this.prompt, this.onTrace);

  final Object prompt;
  final TraceObserver? onTrace;
  final reply = Completer<Reply>();

  void fail(Object error) {
    if (!reply.isCompleted) reply.completeError(error);
  }
}

/// A conversation of many turns.
class TutorSession {
  /// With [options]; no program starts before the first question.
  new(ClaudeOptions options, this.host, {this.patience = turnPatience})
    : _given = options;

  /// What it shares with the other model calls.
  final ModelHost host;

  /// The longest turn.
  final Duration patience;

  final ClaudeOptions _given;
  final _stderr = StderrTail();
  final _queue = Queue<_Ask?>();
  Completer<void>? _wake;
  Future<void>? _running;
  _Ask? _current;

  /// How the program said that it was set up.
  Json lastInit = const {};

  /// Who wrote the last reply.
  Backend backend = Backend.claude;

  /// How many programs ended: the next question then goes to a new one that
  /// knows nothing. One that was replaced in time does not count.
  int restarts = 0;

  /// Sends [prompt], a text or blocks, and gives the reply as it came.
  Future<Reply> askRaw(Object prompt, {TraceObserver? onTrace}) async {
    final ask = _Ask(prompt, onTrace);
    _put(ask);
    _running ??= _run().then((_) => _ended(null), onError: _ended);
    final reply = await ask.reply.future.timeout(patience);
    backend = isFreeBackend ? Backend.free : Backend.claude;
    return reply;
  }

  /// Sends [prompt] and reads the turn that comes back.
  Future<(TutorTurn, Reply)> ask(
    Object prompt, {
    TraceObserver? onTrace,
  }) async {
    final reply = await askRaw(prompt, onTrace: onTrace);
    var raw = reply.structured;
    try {
      raw ??= jsonDecode(reply.text);
      final turn = TutorTurn.read(raw, random: host.random, warn: host.warn);
      return (turn, reply);
    } on FormatException catch (error) {
      host.warn('the reply is no JSON: ${error.message}');
      final said = reprOf(firstChars(reply.text, 200));
      throw SessionError('$noOutputMark; text was: $said');
    } on TurnError catch (error) {
      host.warn('the turn cannot be used: $error');
      throw SessionError(error.message);
    }
  }

  /// Ends the program, after the questions that wait.
  Future<void> close() async {
    final running = _running;
    if (running == null) return;
    _put(null);
    await running;
  }

  void _put(_Ask? ask) {
    _queue.add(ask);
    _wake?.complete();
    _wake = null;
  }

  Future<_Ask?> _next() async {
    while (_queue.isEmpty) {
      await (_wake = Completer()).future;
    }
    return _queue.removeFirst();
  }

  /// Owns the program until the conversation is closed.
  ///
  /// One that was gone before a prompt reached it is replaced, once for each
  /// turn. Whatever else ends it ends this too, and [_ended] tells the others.
  Future<void> _run() async {
    final memory = SessionMemory();
    final options = _given.copyWith(
      onStderr: (line) {
        host.faults.stderrLine(line);
        _stderr.add(line);
        _given.onStderr?.call(line);
      },
    );
    _Ask? unsent;
    do {
      final claude = await ClaudeProcess.start(options);
      try {
        if (unsent != null) {
          await _serve(claude, unsent, memory);
          _current = null;
        }
        unsent = await _untilGone(claude, memory);
      } finally {
        await claude.close();
      }
    } while (unsent != null);
  }

  /// The question for which the program was gone; null once it is closed.
  Future<_Ask?> _untilGone(ClaudeProcess claude, SessionMemory memory) async {
    while (true) {
      final ask = await _next();
      if (ask == null) return null;
      _current = ask;
      try {
        await _serve(claude, ask, memory);
      } on ClaudeGone catch (error) {
        host.warn(
          'the model program was gone before the turn: $error; stderr: '
          '${_stderr.take()}; sending it once more to a new one',
        );
        memory.isLost = true;
        return ask;
      }
      _current = null;
    }
  }

  /// The program is gone: who waits learns it now, not when the time is up.
  void _ended(Object? error, [StackTrace? stack]) {
    _running = null;
    restarts++;
    final waiting = [?_current, ..._queue.nonNulls];
    _current = null;
    _queue.clear();
    if (error == null && waiting.isEmpty) return;
    final found = error == null
        ? const SessionError('the model session closed before replying')
        : host.outages.fromExit(error);
    host.warn(
      'the model program ended: $found; stderr: ${_stderr.take()}; '
      'failing ${waiting.length}',
    );
    host.faults.failed(found);
    for (final ask in waiting) {
      ask.fail(found);
    }
  }

  /// One turn. After an error result or an outage the program goes on: the turn
  /// was read to its end.
  Future<void> _serve(
    ClaudeProcess claude,
    _Ask ask,
    SessionMemory memory,
  ) async {
    final sent = memory.lead(ask.prompt);
    final Reply reply;
    try {
      reply = await host.outages.retrying(() async {
        await claude.send(sent);
        final (messages, steps) = await readTurn(
          claude.turn(),
          warn: host.warn,
          onTrace: ask.onTrace,
        );
        return Reply.read(messages, steps);
      });
    } on Exception catch (error) {
      if (error is! SessionError && error is! ClaudeUnavailable) rethrow;
      host.warn('a model turn failed: $error');
      host.faults.failed(error);
      ask.fail(error);
      return;
    }
    host.faults.succeeded();
    final answer = reply.structured;
    memory.answered(
      ask.prompt,
      pythonTruthOf(answer) ? pythonJsonEncode(answer) : reply.text,
    );
    if (reply.init.isNotEmpty) lastInit = reply.init;
    // Who asked may have gone already.
    if (!ask.reply.isCompleted) ask.reply.complete(reply);
  }
}
